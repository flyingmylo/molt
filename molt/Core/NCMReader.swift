import Foundation

enum NCMError: LocalizedError {
    case notNCM
    case truncated(String)
    case keyDecryptFailed
    case unknownAudioFormat(String)

    var errorDescription: String? {
        switch self {
        case .notNCM: return "不是 NCM 文件（文件头不匹配）"
        case .truncated(let what): return "文件损坏或格式异常：\(what) 不完整"
        case .keyDecryptFailed: return "音频密钥解密失败"
        case .unknownAudioFormat(let hex): return "无法识别解密后的音频格式（文件头 \(hex)）"
        }
    }
}

/// 解密后识别出的真实音频格式。
enum AudioFormat: Equatable, Sendable {
    case flac
    case mp3

    init(sniffing head: [UInt8]) throws {
        if head.starts(with: [0x66, 0x4C, 0x61, 0x43]) { self = .flac; return }   // "fLaC"
        if head.starts(with: [0x49, 0x44, 0x33]) { self = .mp3; return }          // "ID3"
        if head.count >= 2, head[0] == 0xFF, head[1] & 0xE0 == 0xE0 { self = .mp3; return }
        throw NCMError.unknownAudioFormat(head.prefix(4).map { String(format: "%02x", $0) }.joined())
    }

    var fileExtension: String {
        switch self {
        case .flac: return "flac"
        case .mp3: return "mp3"
        }
    }
}

/// NCM 元数据 JSON 里我们关心的字段。
struct NCMTrackInfo: Equatable, Sendable {
    var format: String
    var title: String
    var artists: [String]
    var album: String
    var bitrate: Int?
    var durationMS: Int?
    /// 元数据里的专辑封面地址（网易云 3.x 部分版本的 ncm 不再内嵌封面，只剩这个地址）
    var albumPicURL: URL?
    /// 网易云的歌曲 / 专辑 ID（联网查询曲目序号用）
    var musicID: Int?
    var albumID: Int?

    var artistLine: String { artists.joined(separator: ", ") }
}

/// 已解析的 NCM 容器。
///
/// 布局（全部小端）：
/// ```
/// "CTENFDAM"(8) | 2 字节 | key_len(4) | key_data | meta_len(4) | meta_data
/// | crc32(4) | 1 字节 | cover_frame_len(4) | image_len(4) | 封面 | 填充 | 加密音频流
/// ```
final class NCMReader {
    let url: URL
    let info: NCMTrackInfo
    let cover: Data?
    let detectedFormat: AudioFormat
    let properties: AudioProperties?
    let audioLength: UInt64
    /// NCM 自带元数据且成功解析（否则 info 里的标题只是文件名）
    let hasMetadata: Bool
    /// NCM 带了元数据但解不出来
    let metadataFailed: Bool

    private let handle: FileHandle
    private let audioOffset: UInt64
    private let keystream: [UInt8]

    init(url: URL) throws {
        self.url = url
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let handle = try FileHandle(forReadingFrom: url)
        self.handle = handle

        var threw = false
        defer { if threw { try? handle.close() } }
        do {
            guard try Self.readBytes(handle, 8, "文件头") == Data("CTENFDAM".utf8) else { throw NCMError.notNCM }
            try handle.seek(toOffset: 10)

            // ---- 音频密钥 ----
            let keyLen = Self.le32(try Self.readBytes(handle, 4, "密钥长度"))
            guard keyLen > 0, keyLen % 16 == 0, keyLen <= 1 << 16 else { throw NCMError.truncated("密钥长度") }
            var keyData = try Self.readBytes(handle, keyLen, "密钥")
            for i in 0..<keyData.count { keyData[i] ^= 0x64 }
            let plainKey = try NCMCrypto.aesECBDecrypt(keyData, key: NCMCrypto.coreKey)
            let keyPrefix = Data("neteasecloudmusic".utf8)
            guard plainKey.count > keyPrefix.count, plainKey.starts(with: keyPrefix) else { throw NCMError.keyDecryptFailed }
            keystream = KeyBox.keystream(for: [UInt8](plainKey.dropFirst(keyPrefix.count)))

            // ---- 元数据 ----
            let fallbackName = url.deletingPathExtension().lastPathComponent
            let metaLen = Self.le32(try Self.readBytes(handle, 4, "元数据长度"))
            guard metaLen >= 0, metaLen <= 1 << 24 else { throw NCMError.truncated("元数据长度") }
            // 元数据缺失或损坏都不影响音频：退回到「无标签」，标题用文件名
            var parsedInfo: NCMTrackInfo?
            if metaLen > 0 {
                let raw = try Self.readBytes(handle, metaLen, "元数据")   // 只有读文件失败才会抛出
                parsedInfo = Self.decodeMetadata(raw, fallbackName: fallbackName)
            }
            info = parsedInfo ?? NCMTrackInfo(format: "", title: fallbackName, artists: [], album: "", bitrate: nil, durationMS: nil, albumPicURL: nil)
            hasMetadata = (parsedInfo != nil)
            metadataFailed = (metaLen > 0 && parsedInfo == nil)

            // ---- 封面 ----
            try handle.seek(toOffset: try handle.offset() + 5)   // crc32(4) + 1 字节
            let coverFrameLen = Self.le32(try Self.readBytes(handle, 4, "封面帧长度"))
            let imageLen = Self.le32(try Self.readBytes(handle, 4, "封面长度"))
            guard imageLen <= coverFrameLen, coverFrameLen <= 1 << 28, imageLen <= 64 << 20 else { throw NCMError.truncated("封面长度") }
            if imageLen > 0 {
                cover = try Self.readBytes(handle, imageLen, "封面")
            } else {
                cover = nil
            }
            try handle.seek(toOffset: try handle.offset() + UInt64(coverFrameLen - imageLen))

            // ---- 音频头 ----
            audioOffset = try handle.offset()
            guard fileSize > audioOffset else { throw NCMError.truncated("音频数据") }
            audioLength = fileSize - audioOffset
            guard audioLength >= 64 else { throw NCMError.truncated("音频数据") }
            let head = [UInt8](try Self.readBytes(handle, 64, "音频头"))
            var plainHead = head
            for i in 0..<plainHead.count { plainHead[i] ^= keystream[i] }
            try handle.seek(toOffset: audioOffset)

            detectedFormat = try AudioFormat(sniffing: plainHead)
            properties = detectedFormat == .flac ? FLACParser.streamInfo(fromHead: plainHead) : nil
        } catch {
            threw = true
            throw error
        }
    }

    deinit {
        try? handle.close()
    }

    /// 把解密后的音频流写到 `out`（不含标签）。每写完一块调用一次 `progress`（0...1）。
    func writeDecryptedAudio(to out: URL, progress: ((Double) -> Void)? = nil) throws {
        try handle.seek(toOffset: audioOffset)
        if !FileManager.default.createFile(atPath: out.path, contents: nil) {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: out.path])
        }
        let outHandle = try FileHandle(forWritingTo: out)
        defer { try? outHandle.close() }

        let chunkSize = 1 << 20   // 256 的整数倍，所以同一份 pattern 对每一块都适用
        var pattern = [UInt8](repeating: 0, count: chunkSize)
        for i in 0..<chunkSize { pattern[i] = keystream[i & 0xFF] }   // keystream[i] 已是 f((i+1)&0xFF)

        var written: UInt64 = 0
        var buffer = Data(count: chunkSize)
        while written < audioLength {
            let want = Int(min(UInt64(chunkSize), audioLength - written))
            guard let src = try handle.read(upToCount: want), src.count == want else {
                throw NCMError.truncated("音频数据")
            }
            buffer.count = want
            buffer.withUnsafeMutableBytes { dst in
                src.withUnsafeBytes { raw in
                    let s = raw.bindMemory(to: UInt8.self)
                    let d = dst.bindMemory(to: UInt8.self)
                    for i in 0..<want { d[i] = s[i] ^ pattern[i] }
                }
            }
            try outHandle.write(contentsOf: buffer)
            written += UInt64(want)
            progress?(Double(written) / Double(audioLength))
        }
    }

    // MARK: - Helpers

    private static func readBytes(_ handle: FileHandle, _ count: Int, _ what: String) throws -> Data {
        guard count >= 0, let data = try handle.read(upToCount: count), data.count == count else {
            throw NCMError.truncated(what)
        }
        return data
    }

    private static func le32(_ d: Data) -> Int {
        let b = [UInt8](d)
        return Int(b[0]) | Int(b[1]) << 8 | Int(b[2]) << 16 | Int(b[3]) << 24
    }

    /// NCM 元数据块 → 曲目信息。base64 / AES / JSON 任一环节失败都返回 nil（不代表文件损坏）。
    static func decodeMetadata(_ raw: Data, fallbackName: String) -> NCMTrackInfo? {
        var buf = raw.map { $0 ^ 0x63 }
        let b64Prefix = [UInt8]("163 key(Don't modify):".utf8)
        if buf.starts(with: b64Prefix) {
            let b64 = String(decoding: buf.dropFirst(b64Prefix.count), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let decoded = Data(base64Encoded: b64) else { return nil }
            buf = [UInt8](decoded)
        }
        guard let plain = try? NCMCrypto.aesECBDecrypt(Data(buf), key: NCMCrypto.modifyKey) else { return nil }
        return parseMetadata(String(decoding: plain, as: UTF8.self), fallbackName: fallbackName)
    }

    private static func parseMetadata(_ text: String, fallbackName: String) -> NCMTrackInfo? {
        var json = text
        if json.hasPrefix("music:") { json.removeFirst(6) }
        if let r = json.range(of: "}", options: .backwards) { json = String(json[..<r.upperBound]) }
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else { return nil }
        let title = (obj["musicName"] as? String) ?? (obj["name"] as? String) ?? fallbackName
        var artists: [String] = []
        if let arr = obj["artist"] as? [[Any]] {
            artists = arr.compactMap { $0.first as? String }
        } else if let arr = obj["artist"] as? [String] {
            artists = arr
        } else if let s = obj["artist"] as? String {
            artists = [s]
        }
        let album = (obj["album"] as? String) ?? (obj["albumName"] as? String) ?? ""
        let bitrate = (obj["bitrate"] as? Int) ?? ((obj["bitrate"] as? String).flatMap(Int.init))
        let duration = (obj["duration"] as? Int) ?? ((obj["duration"] as? String).flatMap(Int.init))
        let picString = (obj["albumPic"] as? String) ?? (obj["albumPicUrl"] as? String) ?? ""
        let picURL = URL(string: picString).flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
        return NCMTrackInfo(
            format: (obj["format"] as? String ?? "").lowercased(),
            title: title.isEmpty ? fallbackName : title,
            artists: artists,
            album: album,
            bitrate: bitrate,
            durationMS: duration,
            albumPicURL: picURL,
            musicID: (obj["musicId"] as? Int) ?? (obj["musicId"] as? String).flatMap(Int.init),
            albumID: (obj["albumId"] as? Int) ?? (obj["albumId"] as? String).flatMap(Int.init)
        )
    }
}
