import SwiftUI

struct ItemRow: View {
    @Environment(ConversionStore.self) private var store
    let item: ConversionItem

    var body: some View {
        HStack(spacing: 10) {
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
