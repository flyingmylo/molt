import Foundation

/// 解码后音频流的基本参数（用于在界面上显示）。
struct AudioProperties: Equatable, Sendable {
    var sampleRate: Int
    var channels: Int
    var bitsPerSample: Int
    var totalSamples: Int

    /// 时长（秒），未知时为 nil。
    var duration: Double? {
        guard sampleRate > 0, totalSamples > 0 else { return nil }
        return Double(totalSamples) / Double(sampleRate)
    }
}

/// 从文件开头 64 字节的明文里读取 FLAC 的 STREAMINFO 块。
enum FLACParser {
    /// `head` 必须是已解密的文件开头（至少 42 字节）。失败返回 nil，不抛错。
    static func streamInfo(fromHead head: [UInt8]) -> AudioProperties? {
        guard head.count >= 42, head.starts(with: [0x66, 0x4C, 0x61, 0x43]) else { return nil }
        let blockType = head[4] & 0x7F
        let blockLength = Int(head[5]) << 16 | Int(head[6]) << 8 | Int(head[7])
        guard blockType == 0, blockLength == 34 else { return nil }

        // STREAMINFO 体从 head[8] 开始；前 10 字节是 min/max block size / frame size，
        // 接着 8 字节大端packed 字段。
        var v: UInt64 = 0
        for i in 18..<26 { v = v << 8 | UInt64(head[i]) }
        let sampleRate = Int(v >> 44)
        let channels = Int((v >> 41) & 0x7) + 1
        let bits = Int((v >> 36) & 0x1F) + 1
        let total = Int(v & 0xFFFFFFFFF)
        return AudioProperties(sampleRate: sampleRate, channels: channels, bitsPerSample: bits, totalSamples: total)
    }
}
