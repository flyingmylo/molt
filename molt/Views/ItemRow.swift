import SwiftUI

struct ItemRow: View {
    @Environment(ConversionStore.self) private var store
    let item: ConversionItem
    var leadingIndent: CGFloat = 0

    var body: some View {
        HStack(spacing: 10) {
            if leadingIndent > 0 {
                Spacer().frame(width: leadingIndent)
            }
            statusIcon
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.url.lastPathComponent)
                    .font(.body)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.detailText)
                    .font(.caption)
                    .foregroundStyle(item.state.isFailure ? Color.red : Color.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            if let format = item.format {
                Text(format == .flac ? "FLAC" : "MP3")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.quaternary, in: Capsule())
            }
            if item.state == .converting {
                ProgressView(value: item.progress)
                    .frame(width: 90)
            }
            if item.state == .done {
                Button("显示") { store.revealOutput(item) }
                    .buttonStyle(.link)
            }
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button("在 Finder 中显示源文件") { store.revealSource(item) }
            if item.outputURL != nil {
                Button("在 Finder 中显示输出文件") { store.revealOutput(item) }
            }
            if case .failed = item.state {
                Button("重试") { store.retry(item) }
            }
            if item.state == .done || item.isSkipped {
                // 之前生成的同名输出还在，所以必须覆盖，否则只会再次「已跳过」
                Button("重新转换（覆盖同名文件）") { store.retry(item, overwriting: true) }
            }
            Divider()
            Button("从列表移除") { store.remove(ids: [item.id]) }
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch item.state {
        case .probing:
            ProgressView().controlSize(.small)
        case .pending:
            Image(systemName: "clock").foregroundStyle(.secondary)
        case .converting:
            Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Color.accentColor)
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
        case .skipped:
            Image(systemName: "arrow.uturn.right.circle").foregroundStyle(.secondary)
        }
    }
}

private extension ConversionItem.State {
    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}
