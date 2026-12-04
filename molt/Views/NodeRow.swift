import SwiftUI
import AppKit

/// 列表中的一行：文件夹节点（带展开箭头，由 List(children:) 提供）或文件节点（ItemRow）
struct NodeRow: View {
    @Environment(ConversionStore.self) private var store
    let node: FileNode

    var body: some View {
        switch node.kind {
        case .file(let itemID):
            if let item = store.item(id: itemID) {
                ItemRow(item: item)
            }
        case .folder(let name, let url, let itemCount, _, let outputDisplay):
            HStack(spacing: 8) {
                Text(name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(summary(itemCount: itemCount))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let outputDisplay {
                    Text("→ \(outputDisplay)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help("转换结果会放到这个目录（按输出文件夹设置）")
                }
            }
            .padding(.vertical, 2)
            .contextMenu {
                Button("在 Finder 中显示文件夹") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                Divider()
                Button("移除此文件夹（\(itemCount) 个文件）") {
                    store.remove(ids: Set(node.itemIDs))
                }
            }
        }
    }

    /// 文件夹的状态汇总，如「9 个文件 · 成功 5 · 等待 4」
    private func summary(itemCount: Int) -> String {
        var done = 0, failed = 0, pending = 0, converting = 0
        for id in node.itemIDs {
            guard let item = store.item(id: id) else { continue }
            switch item.state {
            case .probing, .pending: pending += 1
            case .converting: converting += 1
            case .done, .skipped: done += 1
            case .failed: failed += 1
            }
        }
        let text = "\(itemCount) 个文件"
        if done == itemCount, failed == 0 { return text + " · 已完成" }
        var parts: [String] = []
        if converting > 0 { parts.append("正在转换 \(converting)") }
        if done > 0 { parts.append("成功 \(done)") }
        if pending > 0 { parts.append("等待 \(pending)") }
        if failed > 0 { parts.append("失败 \(failed)") }
        return parts.isEmpty ? text : text + " · " + parts.joined(separator: " · ")
    }
}
