import Foundation
import AVFoundation

/// 转换设置（持久化到 UserDefaults）。
struct ConversionOptions: Codable, Equatable, Sendable {
    /// nil = 与源文件同目录（批量添加时见 batchSubfolder）
    var outputFolder: URL?
    /// 通过文件夹批量添加时，结果集中放到该文件夹下这个子目录并保留目录结构；留空 = 原地输出
    var batchSubfolder = "已转换"
    var overwrite = false
    var embedTags = true
    var deepVerify = true
    var trashOriginal = false
    var autoStart = true
    /// NCM 内没有封面时，按元数据里的地址联网下载封面
    var remoteCover = false

    init(outputFolder: URL? = nil, batchSubfolder: String = "已转换", overwrite: Bool = false, embedTags: Bool = true,
         deepVerify: Bool = true, trashOriginal: Bool = false, autoStart: Bool = true, remoteCover: Bool = false) {
        self.outputFolder = outputFolder
        self.batchSubfolder = batchSubfolder
        self.overwrite = overwrite
        self.embedTags = embedTags
        self.deepVerify = deepVerify
        self.trashOriginal = trashOriginal
        self.autoStart = autoStart
        self.remoteCover = remoteCover
    }

    private enum CodingKeys: String, CodingKey {
        case outputFolder, batchSubfolder, overwrite, embedTags, deepVerify, trashOriginal, autoStart, remoteCover
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        batchSubfolder = try c.decodeIfPresent(String.self, forKey: .batchSubfolder) ?? "已转换"
        overwrite = try c.decodeIfPresent(Bool.self, forKey: .overwrite) ?? false
        embedTags = try c.decodeIfPresent(Bool.self, forKey: .embedTags) ?? true
        deepVerify = try c.decodeIfPresent(Bool.self, forKey: .deepVerify) ?? true
        trashOriginal = try c.decodeIfPresent(Bool.self, forKey: .trashOriginal) ?? false
        autoStart = try c.decodeIfPresent(Bool.self, forKey: .autoStart) ?? true
        remoteCover = try c.decodeIfPresent(Bool.self, forKey: .remoteCover) ?? false
        if let path = try c.decodeIfPresent(String.self, forKey: .outputFolder), !path.isEmpty {
            outputFolder = URL(filePath: path, directoryHint: .isDirectory)
        } else {
            outputFolder = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(outputFolder?.path ?? "", forKey: .outputFolder)
        try c.encode(batchSubfolder, forKey: .batchSubfolder)
        try c.encode(overwrite, forKey: .overwrite)
        try c.encode(embedTags, forKey: .embedTags)
        try c.encode(deepVerify, forKey: .deepVerify)
        try c.encode(trashOriginal, forKey: .trashOriginal)
        try c.encode(autoStart, forKey: .autoStart)
        try c.encode(remoteCover, forKey: .remoteCover)
    }
}

enum ConversionOutcome: Sendable {
    case done(output: URL, tagsEmbedded: Bool, warning: String?)
    case skipped(reason: String)
}

/// 记录正在写入的临时文件路径，进程被杀 / 崩溃后下次启动时清理。
enum TempFileJournal {
    private static let key = "moltTempFiles"

    static func register(_ urls: [URL], defaults: UserDefaults = .standard) {
        var set = Set(load(defaults))
        for u in urls { set.insert(u.path) }
        save(Array(set), defaults)
    }

    static func clear(_ urls: [URL], defaults: UserDefaults = .standard) {
        var set = Set(load(defaults))
        for u in urls { set.remove(u.path) }
        save(Array(set), defaults)
    }

    /// 删除上次异常退出遗留的临时文件。
    static func removeStale(defaults: UserDefaults = .standard) {
        let stale = load(defaults)
        guard !stale.isEmpty else { return }
        for p in stale { try? FileManager.default.removeItem(atPath: p) }
        save([], defaults)
    }

    private static func load(_ defaults: UserDefaults) -> [String] {
        defaults.stringArray(forKey: key) ?? []
    }

    private static func save(_ paths: [String], _ defaults: UserDefaults) {
        if paths.isEmpty { defaults.removeObject(forKey: key) } else { defaults.set(paths, forKey: key) }
    }
}

enum ConversionError: LocalizedError {
    case outputExists(URL)
    case verificationFailed(String)
    case writeFailed(URL, String)

    var errorDescription: String? {
        switch self {
        case .outputExists(let url): return "已存在同名文件：\(url.lastPathComponent)"
        case .verificationFailed(let why): return "输出校验失败：\(why)"
        case .writeFailed(let url, let reason): return "无法写入：\(url.path)（\(reason)）"
        }
    }
}

/// 用系统解码器完整解码一遍，确认输出文件可正常播放。
enum AudioVerifier {
    static func decodedFrameCount(at url: URL) throws -> Int {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let capacity = AVAudioFrameCount(1 << 16)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            throw ConversionError.verificationFailed("无法分配解码缓冲区")
        }
        var total = 0
        while true {
            buffer.frameLength = 0
            do {
                try file.read(into: buffer, frameCount: capacity)
            } catch {
                // macOS 26 起，读到文件末尾会抛出 nilError 而不是返回 0 帧；
                // 中途真正的解码错误由下方的帧数比对兜底。
                total += Int(buffer.frameLength)
                break
            }
            let n = Int(buffer.frameLength)
            if n == 0 { break }
            total += n
        }
        // 帧数不完全相等时放一点余量：不同 macOS 版本对 MP3（尤其没有 Xing 头的 VBR）声明的帧数可能是估算值，
        // 而截断 / 解密错误造成的差异远大于此
        if file.length > 0, abs(total - Int(file.length)) > max(4096, Int(file.length) / 100) {
            throw ConversionError.verificationFailed("解码得到 \(total) 帧，文件头声明 \(file.length) 帧")
        }
        return total
    }
}

/// 核心：解密 → 写标签 → 校验 → 落盘。全部为阻塞调用，由调用方放到后台线程。
enum Converter {
    struct ProbeResult: Sendable {
        var info: NCMTrackInfo
        var format: AudioFormat
        var properties: AudioProperties?
        var metadataFailed: Bool
        var hasMetadata: Bool
        /// NCM 内嵌封面的大小（0 = 没有内嵌封面）
        var coverLength: Int
    }

    static func probe(url: URL) throws -> ProbeResult {
        let reader = try NCMReader(url: url)
        return ProbeResult(info: reader.info, format: reader.detectedFormat, properties: reader.properties,
                           metadataFailed: reader.metadataFailed,
                           hasMetadata: reader.hasMetadata,
                           coverLength: reader.cover?.count ?? 0)
    }

    /// 源文件所在目录相对 `root` 的子路径（如 "歌手/专辑"）；root 为 nil 或源文件不在 root 下时为 nil。
    static func relativeDirectory(of source: URL, from root: URL?) -> String? {
        guard let root else { return nil }
        // 目录枚举得到的是解析过符号链接的路径（/tmp → /private/tmp），而 root 可能是用户给的原始路径，两边都要试
        let roots = [root.path, root.standardizedFileURL.path, root.resolvingSymlinksInPath().path]
        let dirs = [source.deletingLastPathComponent().path, source.deletingLastPathComponent().resolvingSymlinksInPath().path]
        for rootPath in Set(roots).sorted(by: { $0.count > $1.count }) {
            for dir in dirs where dir == rootPath || dir.hasPrefix(rootPath + "/") {
                return dir == rootPath ? "" : String(dir.dropFirst(rootPath.count + 1))
            }
        }
        return nil
    }

    private static func append(relative: String?, to base: URL) -> URL {
        guard let relative, !relative.isEmpty else { return base }
        return relative.split(separator: "/").reduce(base) { $0.appendingPathComponent(String($1)) }
    }

    /// 批量子文件夹名拆成合法的路径分量（忽略空值、`.`、`..`，不会逃出 root）；为空 = 原地输出
    private static func batchSubfolderParts(_ options: ConversionOptions) -> [String] {
        options.batchSubfolder
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    /// 输出位置：
    /// - 指定了输出文件夹：`<输出文件夹>/<相对 root 的子路径>/<文件名>`（单个文件没有 root，直接放在文件夹下）
    /// - 未指定：批量添加（有 root）→ `<root>/<batchSubfolder>/<相对子路径>/<文件名>`；单个文件 → 源文件旁
    static func outputURL(for source: URL, format: AudioFormat, root: URL? = nil, options: ConversionOptions) -> URL {
        let name = source.deletingPathExtension().lastPathComponent + "." + format.fileExtension
        var relative = relativeDirectory(of: source, from: root)
        if let folder = options.outputFolder {
            return append(relative: relative, to: folder).appendingPathComponent(name)
        }
        let subParts = batchSubfolderParts(options)
        if let root, !subParts.isEmpty {
            let base = subParts.reduce(root) { $0.appendingPathComponent($1, isDirectory: true) }
            // 之前批量转换的结果就放在 <root>/<sub>/ 里；再次添加整个 root 时，这些文件的输出位置保持不变，
            // 否则会变成 已转换/已转换/…
            if let rel = relative {
                let sub = subParts.joined(separator: "/")
                if rel == sub { relative = "" }
                else if rel.hasPrefix(sub + "/") { relative = String(rel.dropFirst(sub.count + 1)) }
            }
            return append(relative: relative, to: base).appendingPathComponent(name)
        }
        return source.deletingPathExtension().appendingPathExtension(format.fileExtension)
    }

    /// 列表里显示用的输出路径：尽量相对（相对 root 或输出文件夹），否则只显示文件名。
    static func displayPath(output: URL, source: URL, root: URL?, options: ConversionOptions) -> String {
        if let folder = options.outputFolder {
            let rel = relativeDirectory(of: source, from: root) ?? ""
            let parts = ([folder.lastPathComponent] + rel.split(separator: "/").map(String.init) + [output.lastPathComponent])
            return parts.joined(separator: "/")
        }
        if let root, let rel = relativeDirectory(of: output, from: root) {
            return ([rel] + [output.lastPathComponent]).filter { !$0.isEmpty }.joined(separator: "/")
        }
        return output.lastPathComponent
    }

    /// - Parameter remoteCover: 调用方在 NCM 没有内嵌封面时下载好的封面（见 CoverFetcher），仅当 NCM 无封面时使用
    static func convert(url source: URL, root: URL? = nil, options: ConversionOptions, remoteCover: Data? = nil,
                        progress: @escaping (Double) -> Void) throws -> ConversionOutcome {
        let reader = try NCMReader(url: source)
        let format = reader.detectedFormat
        let cover = reader.cover ?? remoteCover
        let out = outputURL(for: source, format: format, root: root, options: options)
        let fm = FileManager.default

        if fm.fileExists(atPath: out.path), !options.overwrite {
            return .skipped(reason: "已存在同名文件：\(out.lastPathComponent)")
        }
        try fm.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)

        let uuid = UUID().uuidString
        let dir = out.deletingLastPathComponent()
        let stem = out.deletingPathExtension().lastPathComponent
        let tempRaw = dir.appendingPathComponent(".\(stem).\(uuid).raw.\(format.fileExtension)")
        let tempOut = dir.appendingPathComponent(".\(stem).\(uuid).tagged.\(format.fileExtension)")
        TempFileJournal.register([tempRaw, tempOut])
        defer {
            try? fm.removeItem(at: tempRaw)
            try? fm.removeItem(at: tempOut)
            TempFileJournal.clear([tempRaw, tempOut])
        }

        try reader.writeDecryptedAudio(to: tempRaw) { p in progress(p * 0.85) }

        // NCM 里既没有元数据也没有封面时不动内部文件自带的标签（避免用文件名覆盖掉原有标题）
        let wantsTags = options.embedTags && (reader.hasMetadata || cover != nil)
        var tagsEmbedded = true
        var tagError: Error?
        if wantsTags {
            do {
                let tags = Tags(
                    title: reader.info.title,
                    artist: reader.info.artistLine,
                    album: reader.info.album,
                    comment: "由 molt 解包，音频未重编码"
                )
                try TagWriter.embed(for: format, input: tempRaw, output: tempOut, tags: tags, cover: cover)
                try fm.removeItem(at: tempRaw)
            } catch {
                // 标签失败不影响音频本身：退回未打标签的音频 + 独立封面文件
                tagsEmbedded = false
                tagError = error
                try? fm.removeItem(at: tempOut)
                try fm.moveItem(at: tempRaw, to: tempOut)
                if let cover {
                    let ext = cover.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? "png" : "jpg"
                    try? cover.write(to: dir.appendingPathComponent("\(stem).\(ext)"))
                }
            }
        } else {
            try fm.moveItem(at: tempRaw, to: tempOut)
        }
        progress(0.9)

        try verify(tempOut, format: format, deep: options.deepVerify)
        progress(0.97)

        do {
            if fm.fileExists(atPath: out.path) {
                if let backup = try fm.replaceItemAt(out, withItemAt: tempOut, backupItemName: nil, options: []) {
                    try? fm.removeItem(at: backup)
                }
            } else {
                try fm.moveItem(at: tempOut, to: out)
            }
        } catch {
            throw ConversionError.writeFailed(out, error.localizedDescription)
        }
        progress(1)

        var warning: String? = nil
        if let e = tagError { warning = "标签写入失败（\(e.localizedDescription)），已输出未加标签的音频和独立封面文件" }
        else if reader.metadataFailed, wantsTags { warning = "元数据解析失败，标题使用了文件名" }
        if options.trashOriginal {
            do { try fm.trashItem(at: source, resultingItemURL: nil) }
            catch { if warning == nil { warning = "输出成功，但原文件未能移到废纸篓（可手动删除）" } }
        }
        return .done(output: out, tagsEmbedded: tagsEmbedded, warning: warning)
    }

    private static func verify(_ url: URL, format: AudioFormat, deep: Bool) throws {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        let head = [UInt8](try h.read(upToCount: 4) ?? Data())
        switch format {
        case .flac:
            guard head.starts(with: [0x66, 0x4C, 0x61, 0x43]) else { throw ConversionError.verificationFailed("输出文件头不是 FLAC") }
        case .mp3:
            let ok = head.starts(with: [0x49, 0x44, 0x33]) || (head.count >= 2 && head[0] == 0xFF && head[1] & 0xE0 == 0xE0)
            guard ok else { throw ConversionError.verificationFailed("输出文件头不是 MP3") }
        }
        guard deep else { return }
        let frames = try AudioVerifier.decodedFrameCount(at: url)
        guard frames > 0 else { throw ConversionError.verificationFailed("完整解码得到 0 帧") }
    }
}
