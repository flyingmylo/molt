import Foundation
import AVFoundation

/// 转换设置（持久化到 UserDefaults）。
struct ConversionOptions: Codable, Equatable, Sendable {
    /// 默认输出文件夹：用户音乐目录下的 molt（访达里的「音乐 › molt」），首次转换时创建
    static let defaultOutputFolder: URL = {
        let music = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music", isDirectory: true)
        return music.appendingPathComponent("molt", isDirectory: true)
    }()

    /// nil = 默认的 `~/Music/molt`
    var outputFolder: URL?
    var overwrite = false
    var embedTags = true
    var deepVerify = true
    var trashOriginal = false
    /// 默认关闭：先把文件/文件夹加进列表确认输出位置，再一次性开始
    var autoStart = false
    /// 默认开启：NCM 内没有封面时，按元数据里的地址联网下载封面
    var remoteCover = true
    /// 默认开启：NCM 元数据里没有曲目序号 / 碟号，开启后按 albumId 从网易云接口查询并写入（见 TrackFetcher）
    var remoteTrack = true

    /// 实际使用的输出文件夹
    var resolvedOutputFolder: URL { outputFolder ?? Self.defaultOutputFolder }

    init(outputFolder: URL? = nil, overwrite: Bool = false, embedTags: Bool = true,
         deepVerify: Bool = true, trashOriginal: Bool = false, autoStart: Bool = false, remoteCover: Bool = true,
         remoteTrack: Bool = true) {
        self.outputFolder = outputFolder
        self.overwrite = overwrite
        self.embedTags = embedTags
        self.deepVerify = deepVerify
        self.trashOriginal = trashOriginal
        self.autoStart = autoStart
        self.remoteCover = remoteCover
        self.remoteTrack = remoteTrack
    }

    /// 持久化格式版本。2 = 联网补全默认开启；没有该字段的旧数据视为 1，加载时把两项联网设置重置为新默认（见 init(from:)）
    private static let currentSchemaVersion = 2

    private enum CodingKeys: String, CodingKey {
        case outputFolder, overwrite, embedTags, deepVerify, trashOriginal, autoStart, remoteCover, remoteTrack
        case schemaVersion
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        overwrite = try c.decodeIfPresent(Bool.self, forKey: .overwrite) ?? false
        embedTags = try c.decodeIfPresent(Bool.self, forKey: .embedTags) ?? true
        deepVerify = try c.decodeIfPresent(Bool.self, forKey: .deepVerify) ?? true
        trashOriginal = try c.decodeIfPresent(Bool.self, forKey: .trashOriginal) ?? false
        autoStart = try c.decodeIfPresent(Bool.self, forKey: .autoStart) ?? false
        remoteCover = try c.decodeIfPresent(Bool.self, forKey: .remoteCover) ?? true
        remoteTrack = try c.decodeIfPresent(Bool.self, forKey: .remoteTrack) ?? true
        // 版本 1 的数据里这两项默认关且每次都落盘，分不清「没动过」和「明确关掉」，统一按新默认重置一次；
        // 之后任何一次保存都会带上版本号，用户再关就是明确的选择，不再重置
        if (try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1) < Self.currentSchemaVersion {
            remoteCover = true
            remoteTrack = true
        }
        if let path = try c.decodeIfPresent(String.self, forKey: .outputFolder), !path.isEmpty {
            outputFolder = URL(filePath: path, directoryHint: .isDirectory)
        } else {
            outputFolder = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(outputFolder?.path ?? "", forKey: .outputFolder)
        try c.encode(overwrite, forKey: .overwrite)
        try c.encode(embedTags, forKey: .embedTags)
        try c.encode(deepVerify, forKey: .deepVerify)
        try c.encode(trashOriginal, forKey: .trashOriginal)
        try c.encode(autoStart, forKey: .autoStart)
        try c.encode(remoteCover, forKey: .remoteCover)
        try c.encode(remoteTrack, forKey: .remoteTrack)
        try c.encode(Self.currentSchemaVersion, forKey: .schemaVersion)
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

    /// 输出位置：`<输出文件夹>/<所选文件夹名>/<源文件相对所选文件夹的子路径>/<文件名>`。
    /// 通过文件夹添加的文件归到与该文件夹同名的子文件夹并保留内部目录结构（如 选择「梁博」→ molt/梁博/专辑/x.flac）；
    /// 单个添加的文件（root == nil）直接放在输出文件夹下。
    /// 输出文件夹就是所选文件夹本身（或位于它内部）时不分组，结果直接落在源文件旁（如 两者都是 ~/Music/ncm → ~/Music/ncm/x.flac）。
    /// 卷根目录没有可用的名字，也不分组。
    static func groupFolderName(for root: URL?, options: ConversionOptions) -> String? {
        guard let root, root.pathComponents.count > 1 else { return nil }
        let outPath = options.resolvedOutputFolder.resolvingSymlinksInPath().path
        let rootPath = root.resolvingSymlinksInPath().path
        if outPath == rootPath || outPath.hasPrefix(rootPath + "/") { return nil }
        return root.lastPathComponent
    }

    static func outputURL(for source: URL, format: AudioFormat, root: URL? = nil, options: ConversionOptions) -> URL {
        let name = source.deletingPathExtension().lastPathComponent + "." + format.fileExtension
        var base = options.resolvedOutputFolder
        if let group = groupFolderName(for: root, options: options) {
            base.appendPathComponent(group, isDirectory: true)
        }
        return append(relative: relativeDirectory(of: source, from: root), to: base)
            .appendingPathComponent(name)
    }

    /// 列表里显示用的输出路径：`<输出文件夹名>/<所选文件夹名>/<子路径>/<文件名>`，如 "molt/梁博/专辑/x.flac"。
    static func displayPath(output: URL, source: URL, root: URL?, options: ConversionOptions) -> String {
        let rel = relativeDirectory(of: source, from: root) ?? ""
        var parts = [options.resolvedOutputFolder.lastPathComponent]
        if let group = groupFolderName(for: root, options: options) { parts.append(group) }
        parts += rel.split(separator: "/").map(String.init)
        parts.append(output.lastPathComponent)
        return parts.joined(separator: "/")
    }

    /// 文件夹节点显示用的输出目录，如 "molt/batch2/OST/"（relative 是所选文件夹内的子路径）
    static func displayDirectory(relative: String, root: URL?, options: ConversionOptions) -> String {
        var parts = [options.resolvedOutputFolder.lastPathComponent]
        if let group = groupFolderName(for: root, options: options) { parts.append(group) }
        parts += relative.split(separator: "/").map(String.init)
        return parts.joined(separator: "/") + "/"
    }

    /// - Parameter remoteCover: 调用方在 NCM 没有内嵌封面时下载好的封面（见 CoverFetcher），仅当 NCM 无封面时使用
    /// - Parameter remoteTrack: 调用方开启「联网补全曲目序号」时查到的序号（见 TrackFetcher），有值时替换音频内部原有的序号
    static func convert(url source: URL, root: URL? = nil, options: ConversionOptions, remoteCover: Data? = nil,
                        remoteTrack: TrackNumber? = nil, progress: @escaping (Double) -> Void) throws -> ConversionOutcome {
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

        // NCM 里既没有元数据也没有封面时不动内部文件自带的标签；没有元数据但有封面时只写封面（避免用文件名覆盖掉原有标题）
        let wantsTags = options.embedTags && (reader.hasMetadata || cover != nil)
        var tagsEmbedded = wantsTags
        var tagError: Error?
        if wantsTags {
            do {
                var tags: Tags?
                if reader.hasMetadata {
                    tags = Tags(
                        title: reader.info.title,
                        artist: reader.info.artistLine,
                        album: reader.info.album,
                        trackNumber: remoteTrack?.number, trackTotal: remoteTrack?.total,
                        discNumber: remoteTrack?.disc, discTotal: remoteTrack?.discTotal
                    )
                }   // 没有元数据时为 nil：只写封面，音频内部原有的标题 / 歌手 / 专辑原样保留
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
                // backupItemName 为 nil 时系统不会保留备份，成功后不要再去删返回的 URL（macOS 26 上它就是 out 本身）
                try fm.replaceItem(at: out, withItemAt: tempOut, backupItemName: nil, options: [], resultingItemURL: nil)
            } else {
                try fm.moveItem(at: tempOut, to: out)
            }
        } catch {
            throw ConversionError.writeFailed(out, error.localizedDescription)
        }
        progress(1)

        var warnings: [String] = []
        if let e = tagError { warnings.append("标签写入失败（\(e.localizedDescription)），已输出未加标签的音频和独立封面文件") }
        else if reader.metadataFailed, wantsTags { warnings.append("元数据解析失败，未写入标题 / 歌手 / 专辑（保留音频内部原有的标签）") }
        if options.trashOriginal {
            do { try fm.trashItem(at: source, resultingItemURL: nil) }
            catch { warnings.append("原文件未能移到废纸篓（可手动删除）") }
        }
        return .done(output: out, tagsEmbedded: tagsEmbedded, warning: warnings.isEmpty ? nil : warnings.joined(separator: "；"))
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
