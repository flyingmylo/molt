import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(ConversionStore.self) private var store
    @State private var selection: Set<UUID> = []
    @State private var collapsed: Set<UUID> = []   // 已折叠的文件夹
    @State private var isDropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if store.items.isEmpty {
                    emptyState
                } else {
                    list
                }
                if isDropTargeted { dropOverlay }
            }
            Divider()
            bottomBar
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
        .navigationTitle("")   // 标题栏不显示应用名
        .toolbar {
            // 每个按钮单独一个 ToolbarItem：各自有独立的背景，不合并成一块
            ToolbarItem(placement: .primaryAction) {
                Button { store.addFilesViaPanel() } label: { Label("添加文件", systemImage: "doc.badge.plus") }
                    .labelStyle(.titleAndIcon)   // 图标下方显示文字
                    .help("添加 NCM 文件（⌘O）")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { store.addFolderViaPanel() } label: { Label("添加文件夹", systemImage: "folder.badge.plus") }
                    .labelStyle(.titleAndIcon)
                    .help("添加文件夹（⇧⌘O）")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { store.remove(selection: selection); selection.removeAll() } label: { Label("移除所选", systemImage: "minus") }
                    .labelStyle(.titleAndIcon)
                    .disabled(selection.isEmpty)
                    .help("从列表移除（不会删除文件）")
            }
        }
    }

    // MARK: - 列表 / 空状态

    /// 树形列表（不用 List 自带的大纲三角形，文件夹行以文件夹图标开头，点图标展开 / 折叠）：
    /// 所选的顶层文件夹 → 子目录 → 文件；单个添加的文件直接在顶层
    private var list: some View {
        List(selection: $selection) {
            ForEach(visibleRows) { row in
                NodeRow(node: row.node, depth: row.depth,
                        isCollapsed: collapsed.contains(row.node.id),
                        onToggle: { toggleCollapse(row.node.id) })
                    .tag(row.node.id)
            }
        }
        .onDeleteCommand {
            store.remove(selection: selection)
            selection.removeAll()
        }
    }

    private struct Row: Identifiable {
        let node: FileNode
        let depth: Int
        var id: UUID { node.id }
    }

    /// 按展开状态把树拍平成行
    private var visibleRows: [Row] {
        var rows: [Row] = []
        func walk(_ nodes: [FileNode], _ depth: Int) {
            for node in nodes {
                rows.append(Row(node: node, depth: depth))
                if let children = node.children, !collapsed.contains(node.id) {
                    walk(children, depth + 1)
                }
            }
        }
        walk(store.nodes, 0)
        return rows
    }

    private func toggleCollapse(_ id: UUID) {
        withAnimation(.easeInOut(duration: 0.18)) {
            if collapsed.contains(id) { collapsed.remove(id) } else { collapsed.insert(id) }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "music.note.list")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(.secondary)
            Text("拖入 .ncm 文件或文件夹")
                .font(.title2.weight(.medium))
            Text("网易云音乐下载的 NCM 文件会被解密为可任意播放的 FLAC / MP3，\n音频不重编码，并写入标题、艺术家、专辑与封面。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button("选择文件…") { store.addFilesViaPanel() }
                    .buttonStyle(.borderedProminent)
                Button("选择文件夹…") { store.addFolderViaPanel() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private var dropOverlay: some View {
        RoundedRectangle(cornerRadius: 12)
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 4, dash: [12]))
            .background(Color.accentColor.opacity(0.08))
            .overlay {
                Text("松开以添加")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
            }
            .padding(10)
            .allowsHitTesting(false)
    }

    // MARK: - 底栏

    private var bottomBar: some View {
        HStack(spacing: 12) {
            if store.isRunning {
                ProgressView(value: store.overallProgress)
                    .frame(width: 140)
                Text(store.statusText)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text(store.statusText)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if store.isRunning {
                Button("停止") { store.stop() }
                    .disabled(store.stopRequested)
                    .help("当前文件转完后停止，其余保持等待")
            }
            Button("清空已处理") { store.clearFinished() }
                .disabled(store.finishedCount == 0)
            Button("开始转换") { store.start() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(store.isRunning || store.pendingCount == 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - 拖放

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        Task { @MainActor in
            var urls: [URL] = []
            for p in providers {
                guard let item = try? await p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) else { continue }
                var url: URL? = item as? URL
                if url == nil, let d = item as? Data { url = URL(dataRepresentation: d, relativeTo: nil) }
                if url == nil, let s = item as? String { url = URL(string: s) }
                if let url { urls.append(url) }
            }
            if !urls.isEmpty { store.add(urls: urls) }
        }
        return true
    }
}
