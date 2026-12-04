import Foundation
import Observation

/// 列表中的一条转换任务。
@MainActor
@Observable
final class ConversionItem: Identifiable {
    enum State: Equatable {
        case probing
        case pending
        case converting
        case done
        case failed(String)
        case skipped(String)
    }

    let id = UUID()
    let url: URL
    /// 通过文件夹批量添加时，所添加的那个文件夹；单个添加的文件为 nil
    let root: URL?
    var state: State = .probing
    var progress: Double = 0
    var fileSize: Int64?
    var info: NCMTrackInfo?
    var format: AudioFormat?
    var properties: AudioProperties?
    /// NCM 内嵌封面的大小，0 = 没有（此时可按 info.albumPicURL 联网下载）
    var coverLength = 0
    /// NCM 里的元数据解不出来（标题退回了文件名）
    var metadataFailed = false
    /// 转换过程中的阶段性说明（如「正在下载封面…」），显示在第二行
    var phaseText: String?
    var outputURL: URL?
    /// 列表里显示的输出路径（输出文件夹名/所选文件夹名/子路径/文件名），由 store 在完成后填写
    var outputDisplay: String?
    /// 等待中的条目预计的输出位置（显示用），由 store 在探测完成和设置变化时填写
    var plannedOutput: String?
    var note: String?
    /// 下一次转换时忽略「覆盖同名文件」设置强制覆盖（重新转换用），用完即清
    var overwriteOnce = false

    init(url: URL, root: URL? = nil) {
        self.url = url
        self.root = root
        self.fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) }
    }

    var isSkipped: Bool {
        if case .skipped = state { return true }
        return false
    }

    var isFinished: Bool {
        switch state {
        case .done, .failed, .skipped: return true
        default: return false
        }
    }

    var isPendingOrProbing: Bool {
        state == .probing || state == .pending
    }

    var technicalSummary: String? {
        guard let format else { return nil }
        switch format {
        case .flac:
            guard let p = properties else { return "FLAC" }
            return "FLAC · \(p.bitsPerSample)bit · \(Fmt.sampleRate(p.sampleRate))" + (p.duration.map { " · \(Fmt.duration($0))" } ?? "")
        case .mp3:
            var parts = ["MP3"]
            if let b = info?.bitrate, b > 0 { parts.append(Fmt.bitrate(b)) }
            if let ms = info?.durationMS, ms > 0 { parts.append(Fmt.duration(Double(ms) / 1000)) }
            return parts.joined(separator: " · ")
        }
    }

    /// 列表第二行的说明文字。
    var detailText: String {
        switch state {
        case .probing:
            return "正在读取…"
        case .pending:
            var parts = [technicalSummary, coverLength > 0 ? "有封面" : "无封面", fileSize.map(Fmt.fileSize)].compactMap { $0 }
            if let plannedOutput { parts.append("将输出到 " + plannedOutput) }
            return parts.joined(separator: " · ")
        case .converting:
            return phaseText ?? "正在转换 \(Int(progress * 100))%"
        case .done:
            var parts = [technicalSummary, "→ " + (outputDisplay ?? outputURL?.lastPathComponent ?? "")].compactMap { $0 }
            if let note { parts.append(note) }
            return parts.joined(separator: " · ")
        case .failed(let message):
            return message
        case .skipped(let reason):
            return reason
        }
    }
}

enum Fmt {
    static func duration(_ seconds: Double) -> String {
        let t = Int(seconds.rounded())
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    static func sampleRate(_ hz: Int) -> String {
        hz % 1000 == 0 ? "\(hz / 1000) kHz" : String(format: "%.1f kHz", Double(hz) / 1000)
    }

    static func bitrate(_ bps: Int) -> String {
        bps >= 1_000_000 ? String(format: "%.1f Mbps", Double(bps) / 1_000_000) : "\(bps / 1000) kbps"
    }

    static func fileSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
