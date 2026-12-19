import Foundation

/// 要写入音频文件的标签。
struct Tags: Equatable, Sendable {
    var title: String
    var artist: String
    var album: String
    /// 曲目序号 / 总数、碟号 / 总碟数（网易云接口提供）。nil = 不写，音频内部原有的对应字段保留
    var trackNumber: Int? = nil
    var trackTotal: Int? = nil
    var discNumber: Int? = nil
    var discTotal: Int? = nil
}

/// 给已解密的音频流写入标签与封面（不重编码，音频帧原样复制）。
enum TagWriter {
    enum TagError: LocalizedError {
        case notFLAC
        case notMP3
        case tooLarge

        var errorDescription: String? {
            switch self {
            case .notFLAC: return "解密后的数据不是有效的 FLAC 流（元数据块损坏）"
            case .notMP3: return "解密后的数据不是有效的 MP3 流"
            case .tooLarge: return "标签数据过大，无法写入"
            }
        }
    }

    /// - Parameter tags: 要写入的标签；nil（NCM 没有元数据）时只写封面，音频内部原有的文字标签原样保留
    static func embed(for format: AudioFormat, input: URL, output: URL, tags: Tags?, cover: Data?) throws {
        switch format {
        case .flac: try writeFLAC(input: input, output: output, tags: tags, cover: cover)
        case .mp3: try writeMP3(input: input, output: output, tags: tags, cover: cover)
        }
    }

    // MARK: - FLAC

    /// 结构：`fLaC` + 若干块（块头 4 字节：type|last, 24 位长度）。替换掉 VORBIS_COMMENT(4) 与 PICTURE(6)，其余块原样保留。
    private static func writeFLAC(input: URL, output: URL, tags: Tags?, cover: Data?) throws {
        let inHandle = try FileHandle(forReadingFrom: input)
        defer { try? inHandle.close() }
        guard let magic = try inHandle.read(upToCount: 4), magic == Data("fLaC".utf8) else { throw TagError.notFLAC }

        var kept: [(type: UInt8, data: Data)] = []
        var extraCommentFields: [String] = []
        var streamInfo: Data?
        var originalPicture: Data?
        var originalComment: Data?
        var originalVendor = Data()
        while true {
            guard let h = try inHandle.read(upToCount: 4), h.count == 4 else { throw TagError.notFLAC }
            let b = [UInt8](h)
            let type = b[0] & 0x7F
            let isLast = b[0] & 0x80 != 0
            let length = Int(b[1]) << 16 | Int(b[2]) << 8 | Int(b[3])
            let body: Data
            if length == 0 {
                body = Data()                                   // read(upToCount: 0) 会返回 nil，需要单独处理
            } else {
                guard let d = try inHandle.read(upToCount: length), d.count == length else { throw TagError.notFLAC }
                body = d
            }
            if type == 0 { streamInfo = body }
            if type == 4 {
                originalComment = body
                originalVendor = vorbisVendor(in: body) ?? Data()
                if let tags { extraCommentFields = otherVorbisFields(in: body, replacing: replacedVorbisKeys.union(sequenceFields(tags).map(\.key))) }
            }
            if type == 6 { originalPicture = body }
            if type != 0 && type != 4 && type != 6 { kept.append((type, body)) }
            if isLast { break }
        }
        guard let si = streamInfo, si.count == 34 else { throw TagError.notFLAC }

        var blocks: [(type: UInt8, data: Data)] = [(0, si)]
        if let tags {
            blocks.append((4, vorbisComment(tags, vendor: originalVendor, extraFields: extraCommentFields)))
        } else if let originalComment {
            blocks.append((4, originalComment))               // 没有元数据：原有的注释块原样保留
        }
        if let cover {
            blocks.append((6, pictureBlock(cover)))
        } else if let originalPicture {
            blocks.append((6, originalPicture))               // NCM 没带封面时保留流里原有的封面
        }
        blocks.append(contentsOf: kept)

        var out = Data("fLaC".utf8)
        for (i, block) in blocks.enumerated() {
            // 块长度只有 24 位；NCMReader 允许的封面（64 MiB）比它能装下的（16 MiB）大，不能让长度被截断
            guard block.data.count <= 0xFFFFFF else { throw TagError.tooLarge }
            out.append(block.type | (i == blocks.count - 1 ? 0x80 : 0x00))
            out.append(UInt8(block.data.count >> 16 & 0xFF))
            out.append(UInt8(block.data.count >> 8 & 0xFF))
            out.append(UInt8(block.data.count & 0xFF))
            out.append(block.data)
        }
        try write(out, thenRestOf: inHandle, to: output)
    }

    private static let replacedVorbisKeys: Set<String> = ["TITLE", "ARTIST", "ALBUM"]

    /// 有值的曲目序号 / 碟号字段（FLAC 键名）
    private static func sequenceFields(_ tags: Tags) -> [(key: String, value: Int)] {
        [("TRACKNUMBER", tags.trackNumber), ("TRACKTOTAL", tags.trackTotal),
         ("DISCNUMBER", tags.discNumber), ("DISCTOTAL", tags.discTotal)]
            .compactMap { key, value in value.map { (key, $0) } }
    }

    /// 有值的曲目序号 / 碟号帧：TRCK "n/m"、TPOS "d/nd"（没有总数时只写 n / d）
    private static func sequenceFrames(_ tags: Tags) -> [(id: String, text: String)] {
        var out: [(String, String)] = []
        if let n = tags.trackNumber { out.append(("TRCK", tags.trackTotal.map { "\(n)/\($0)" } ?? "\(n)")) }
        if let d = tags.discNumber { out.append(("TPOS", tags.discTotal.map { "\(d)/\($0)" } ?? "\(d)")) }
        return out
    }

    /// 取出原有 VORBIS_COMMENT 里不在 `replaced` 里的字段（如 DATE、GENRE；没查到序号时也包括 TRACKNUMBER）。
    private static func otherVorbisFields(in body: Data, replacing replaced: Set<String>) -> [String] {
        let b = [UInt8](body)
        func le32(_ at: Int) -> Int? {
            guard at + 4 <= b.count else { return nil }
            return Int(b[at]) | Int(b[at + 1]) << 8 | Int(b[at + 2]) << 16 | Int(b[at + 3]) << 24
        }
        guard let vendorLen = le32(0), vendorLen >= 0, 4 + vendorLen + 4 <= b.count else { return [] }
        var pos = 4 + vendorLen
        guard let count = le32(pos) else { return [] }
        pos += 4
        var out: [String] = []
        for _ in 0..<count {
            guard let len = le32(pos), len >= 0, pos + 4 + len <= b.count else { break }
            let field = String(decoding: b[pos + 4..<pos + 4 + len], as: UTF8.self)
            pos += 4 + len
            let key = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)?.uppercased() ?? ""
            if !key.isEmpty, !replaced.contains(key) { out.append(field) }
        }
        return out
    }

    /// 原有 VORBIS_COMMENT 的 vendor 字符串（块开头：4 字节小端长度 + 内容）
    private static func vorbisVendor(in body: Data) -> Data? {
        let b = [UInt8](body)
        guard b.count >= 4 else { return nil }
        let n = Int(b[0]) | Int(b[1]) << 8 | Int(b[2]) << 16 | Int(b[3]) << 24
        guard n >= 0, 4 + n <= b.count else { return nil }
        return Data(b[4..<4 + n])
    }

    /// vendor 沿用原文件的（如 Lavf58.76.100），不写工具名。
    private static func vorbisComment(_ tags: Tags, vendor: Data, extraFields: [String] = []) -> Data {
        var fields: [String] = ["TITLE=\(tags.title)"]
        if !tags.artist.isEmpty { fields.append("ARTIST=\(tags.artist)") }
        if !tags.album.isEmpty { fields.append("ALBUM=\(tags.album)") }
        for (key, value) in sequenceFields(tags) { fields.append("\(key)=\(value)") }
        fields.append(contentsOf: extraFields)

        var body = Data()
        body.append(contentsOf: le32(vendor.count))
        body.append(vendor)
        body.append(contentsOf: le32(fields.count))
        for f in fields {
            let d = Data(f.utf8)
            body.append(contentsOf: le32(d.count))
            body.append(d)
        }
        return body
    }

    private static func pictureBlock(_ image: Data) -> Data {
        var d = Data()
        d.append(contentsOf: be32(3))                                   // 3 = Cover (front)
        let mime = Data((isPNG(image) ? "image/png" : "image/jpeg").utf8)
        d.append(contentsOf: be32(mime.count)); d.append(mime)
        d.append(contentsOf: be32(0))                                   // description（空）
        d.append(contentsOf: be32(0))                                   // width（未知）
        d.append(contentsOf: be32(0))                                   // height（未知）
        d.append(contentsOf: be32(0))                                   // depth
        d.append(contentsOf: be32(0))                                   // indexed colors
        d.append(contentsOf: be32(image.count)); d.append(image)
        return d
    }

    private static func isPNG(_ d: Data) -> Bool { d.starts(with: [0x89, 0x50, 0x4E, 0x47]) }

    // MARK: - MP3 (ID3v2)

    /// 若已有 ID3v2.3/2.4 标签，保留其中与我们无关的帧；整段音频（含原标签之外的部分）原样复制。
    private static func writeMP3(input: URL, output: URL, tags: Tags?, cover: Data?) throws {
        let inHandle = try FileHandle(forReadingFrom: input)
        defer { try? inHandle.close() }
        guard let hdr = try inHandle.read(upToCount: 10), hdr.count == 10 else { throw TagError.notMP3 }
        let h = [UInt8](hdr)

        var version: UInt8 = 3
        var keptFrames: [Data] = []
        var audioStart: UInt64 = 0

        if h.starts(with: [0x49, 0x44, 0x33]) {                         // "ID3"
            version = h[3]
            let flags = h[5]
            let size = syncsafe(Array(h[6..<10]))
            guard size <= 64 << 20, let body = try inHandle.read(upToCount: size), body.count == size else { throw TagError.notMP3 }
            try inHandle.seek(toOffset: 10 + UInt64(size) + (flags & 0x10 != 0 ? 10 : 0))   // 跳过 footer
            audioStart = try inHandle.offset()
            if (version == 3 || version == 4), flags & 0x80 == 0 {
                // NCM 没带封面时保留流里原有的 APIC；没有元数据时其余帧也全部保留
                var replaced: Set<String> = tags.map { replacedFrameIDs.union(sequenceFrames($0).map(\.id)) } ?? []
                if cover != nil { replaced.insert("APIC") }                          // 有新封面时旧封面不保留
                keptFrames = parseID3Frames(body, version: version, tagFlags: flags, replacing: replaced)
            } else {
                version = 3                                                // v2.2 / 整体 unsync：旧标签整体丢弃
            }
        } else {
            try inHandle.seek(toOffset: 0)
        }
        if version != 3 && version != 4 { version = 3 }

        var body = Data()
        for f in keptFrames { body.append(f) }
        if let tags {
            body.append(frame(id: "TIT2", body: utf16Text(tags.title), version: version))
            if !tags.artist.isEmpty { body.append(frame(id: "TPE1", body: utf16Text(tags.artist), version: version)) }
            if !tags.album.isEmpty { body.append(frame(id: "TALB", body: utf16Text(tags.album), version: version)) }
            for (id, text) in sequenceFrames(tags) { body.append(frame(id: id, body: utf16Text(text), version: version)) }
        }
        if let cover { body.append(frame(id: "APIC", body: apicBody(cover), version: version)) }
        guard body.count < 1 << 28 else { throw TagError.tooLarge }

        var out = Data("ID3".utf8)
        out.append(version); out.append(0x00); out.append(0x00)
        out.append(contentsOf: syncsafeBytes(body.count))
        out.append(body)

        try inHandle.seek(toOffset: audioStart)
        try write(out, thenRestOf: inHandle, to: output)
    }

    private static let replacedFrameIDs: Set<String> = ["TIT2", "TPE1", "TALB", "APIC"]

    private static func parseID3Frames(_ body: Data, version: UInt8, tagFlags: UInt8, replacing replaced: Set<String>) -> [Data] {
        let b = [UInt8](body)
        var pos = 0
        if tagFlags & 0x40 != 0 {                                           // 扩展头
            guard b.count >= 4 else { return [] }
            pos = version == 4 ? syncsafe(Array(b[0..<4])) : 4 + readBE32(Array(b[0..<4]))
            guard pos >= 0, pos <= b.count else { return [] }
        }
        var kept: [Data] = []
        while pos + 10 <= b.count {
            let id = String(decoding: b[pos..<pos + 4], as: UTF8.self)
            guard id.allSatisfy({ $0.isUppercase || $0.isNumber }) else { break }   // padding
            let sizeField = Array(b[pos + 4..<pos + 8])
            let size = version == 4 ? syncsafe(sizeField) : readBE32(sizeField)
            let frameFlags = UInt16(b[pos + 8]) << 8 | UInt16(b[pos + 9])
            guard size >= 0, size <= b.count - pos - 10 else { break }
            // 压缩 / 加密 / 分组的帧无法安全保留
            let risky = version == 4 ? frameFlags & 0x004C != 0 : frameFlags & 0x00E0 != 0
            if !replaced.contains(id), !risky {
                var f = Data(id.utf8)
                f.append(contentsOf: sizeField)
                f.append(b[pos + 8]); f.append(b[pos + 9])
                f.append(contentsOf: b[pos + 10..<pos + 10 + size])
                kept.append(f)
            }
            pos += 10 + size
        }
        return kept
    }

    private static func frame(id: String, body: Data, version: UInt8) -> Data {
        var d = Data(id.utf8)
        d.append(contentsOf: version == 4 ? syncsafeBytes(body.count) : be32(body.count))
        d.append(0x00); d.append(0x00)
        d.append(body)
        return d
    }

    /// 编码字节 1 = UTF-16 + BOM；帧内文本以 00 00 结尾。
    private static func utf16Text(_ s: String) -> Data {
        var d = s.data(using: .utf16LittleEndian, allowLossyConversion: false) ?? Data()
        if d.starts(with: [0xFF, 0xFE]) { d = d.dropFirst(2) }
        return Data([0x01, 0xFF, 0xFE]) + d + Data([0x00, 0x00])
    }

    private static func apicBody(_ image: Data) -> Data {
        var d = Data([0x01])
        d.append(Data((isPNG(image) ? "image/png" : "image/jpeg").utf8))
        d.append(0x00)
        d.append(0x03)                                                     // 3 = Cover (front)
        d.append(contentsOf: [0xFF, 0xFE, 0x00, 0x00])                     // 空描述
        d.append(image)
        return d
    }

    // MARK: - 基础

    private static func write(_ header: Data, thenRestOf src: FileHandle, to output: URL) throws {
        if !FileManager.default.createFile(atPath: output.path, contents: header) {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: output.path])
        }
        let out = try FileHandle(forWritingTo: output)
        defer { try? out.close() }
        try out.seek(toOffset: UInt64(header.count))
        while let chunk = try src.read(upToCount: 1 << 20), !chunk.isEmpty {
            try out.write(contentsOf: chunk)
        }
    }

    private static func le32(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24 & 0xFF)] }
    private static func readBE32(_ b: [UInt8]) -> Int { Int(b[0]) << 24 | Int(b[1]) << 16 | Int(b[2]) << 8 | Int(b[3]) }
    private static func be32(_ v: Int) -> [UInt8] { [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
    private static func syncsafe(_ b: [UInt8]) -> Int { Int(b[0] & 0x7F) << 21 | Int(b[1] & 0x7F) << 14 | Int(b[2] & 0x7F) << 7 | Int(b[3] & 0x7F) }
    private static func syncsafeBytes(_ v: Int) -> [UInt8] { [UInt8(v >> 21 & 0x7F), UInt8(v >> 14 & 0x7F), UInt8(v >> 7 & 0x7F), UInt8(v & 0x7F)] }
}
