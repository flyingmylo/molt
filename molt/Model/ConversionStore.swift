import Foundation
import AppKit
import Observation
import UniformTypeIdentifiers

/// 所有任务的状态中心。所有方法都必须在主线程调用。
@MainActor
@Observable
final class ConversionStore {
    private(set) var items: [ConversionItem] = [] {
        didSet { rebuildTree() }
    }
    /// 列表的树形结构（所选文件夹 → 子目录 → 文件），只在任务列表或输出设置变化时重建
    private(set) var nodes: [FileNode] = []
    private var itemsByID: [UUID: ConversionItem] = [:]
    var isRunning = false
    /// 用户点了「停止」：当前文件转完后不再取下一个
    private(set) var stopRequested = false
    /// 用户停止过这一批：之后才探测完的条目不再自动触发转换，直到用户再次点「开始转换」或添加新文件
    private var autoStartSuppressed = false
    /// 联网补全曲目序号的查询结果：albumId → 专辑歌曲表或失败原因。每次开始转换时清空；同一专辑一批只查一次，失败也记住原因，避免反复超时
    private enum TrackLookup {
        case songs([Int: TrackNumber])
        case failed(String)
    }
    private var trackCache: [Int: TrackLookup] = [:]
    var options: ConversionOptions {
        didSet {
            saveOptions()
            refreshPlannedOutputs()
            rebuildTree()
        }
    }

    private let defaults: UserDefaults
    private static let optionsKey = "ConversionOptions"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        options = Self.loadOptions(from: defaults)
        TempFileJournal.removeStale(defaults: defaults)
    }

    private func rebuildTree() {
        nodes = FileTreeBuilder.build(items: items, options: options)
        itemsByID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - 添加

    func add(urls: [URL]) {
        autoStartSuppressed = false
        Task {
            // 目录遍历可能很慢（比如拖进了整个主目录），放到后台
            let files = await Task.detached(priority: .userInitiated) {
                urls.flatMap { Self.expand($0) }
            }.value
            appendAndProbe(files)
        }
    }

    private func appendAndProbe(_ files: [(url: URL, root: URL?)]) {
        // 同一文件通过不同文件夹添加时输出位置不同，算作不同的任务；同一文件 + 同一文件夹才是重复
        let existing = Set(items.map { Self.dedupeKey($0.url, $0.root) })
        var seen: Set<String> = []
        let fresh = files
            .map { (url: $0.url.standardizedFileURL, root: $0.root?.standardizedFileURL) }
            .filter { !existing.contains(Self.dedupeKey($0.url, $0.root)) && seen.insert(Self.dedupeKey($0.url, $0.root)).inserted }
            // 按完整路径排序：同一文件夹的文件在列表里挨在一起
            .sorted { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
        guard !fresh.isEmpty else { return }
        let new = fresh.map { ConversionItem(url: $0.url, root: $0.root) }
        items.append(contentsOf: new)
        for item in new { probe(item) }
        autoStartIfNeeded()
    }

    private static func dedupeKey(_ url: URL, _ root: URL?) -> String {
        url.path + "\u{1}" + (root?.path ?? "")
    }

    /// 文件直接加入；文件夹递归搜索 .ncm（跳过隐藏项与 Package），并记下所添加的文件夹作为 root（决定输出位置）。
    nonisolated static func expand(_ url: URL) -> [(url: URL, root: URL?)] {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return [] }
        if isDir.boolValue {
            let isPackage = (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage ?? false
            guard !url.lastPathComponent.hasPrefix("."), !isPackage,
                  let e = fm.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
            else { return [] }
            var out: [(url: URL, root: URL?)] = []
            for case let f as URL in e where f.pathExtension.lowercased() == "ncm" {
                out.append((url: f, root: url))
            }
            return out
        }
        return url.pathExtension.lowercased() == "ncm" ? [(url: url, root: nil)] : []
    }

    private func probe(_ item: ConversionItem) {
        item.state = .probing
        let url = item.url
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { try Converter.probe(url: url) } }.value
            switch result {
            case .success(let p):
                item.info = p.info
                item.format = p.format
                item.properties = p.properties
                item.coverLength = p.coverLength
                item.metadataFailed = p.metadataFailed
                item.state = .pending
                item.plannedOutput = plannedOutput(for: item, format: p.format)
            case .failure(let error):
                item.state = .failed(error.localizedDescription)
            }
            autoStartIfNeeded()
        }
    }

    /// 等待中的条目预计输出到哪里（列表里回显，让用户在开始前确认）
    private func plannedOutput(for item: ConversionItem, format: AudioFormat) -> String {
        Converter.displayPath(output: Converter.outputURL(for: item.url, format: format, root: item.root, options: options),
                              source: item.url, root: item.root, options: options)
    }

    /// 输出设置变化后，还没开始的条目重新计算预计输出位置
    private func refreshPlannedOutputs() {
        for item in items where item.isPendingOrProbing {
            if let f = item.format { item.plannedOutput = plannedOutput(for: item, format: f) }
        }
    }

    // MARK: - 转换

    /// 用户主动开始（按钮 / 菜单 / 重试）。
    func start() {
        autoStartSuppressed = false
        startLoop()
    }

    private func autoStartIfNeeded() {
        if options.autoStart, !autoStartSuppressed { startLoop() }
    }

    /// 串行地把所有「等待」的条目转完；已经在跑或用户已停止时不做事。
    private func startLoop() {
        guard !isRunning else { return }
        stopRequested = false
        trackCache = [:]
        isRunning = true
        Task {
            defer {
                isRunning = false
                stopRequested = false
            }
            while !stopRequested, let item = items.first(where: { $0.state == .pending }) {
                await convert(item)
            }
        }
    }

    /// 当前文件转完后停止；剩余条目保持「等待」，直到用户再次开始或添加新文件。
    func stop() {
        stopRequested = true
        autoStartSuppressed = true
    }

    private func convert(_ item: ConversionItem) async {
        item.state = .converting
        item.progress = 0
        item.note = nil
        item.phaseText = nil
        item.outputURL = nil
        item.outputDisplay = nil
        let url = item.url
        let root = item.root
        var opts = self.options
        if item.overwriteOnce {
            opts.overwrite = true
            item.overwriteOnce = false
        }

        // NCM 没有内嵌封面时，按元数据里的地址联网下载；失败不影响转换。
        // 输出文件已存在且不覆盖时，这次只会得到「已跳过」，不必浪费流量去下载。
        var remoteCover: Data? = nil
        var coverWarning: String? = nil
        let willSkip: Bool = {
            guard !opts.overwrite, let format = item.format else { return false }
            let out = Converter.outputURL(for: url, format: format, root: root, options: opts)
            return FileManager.default.fileExists(atPath: out.path)
        }()
        if opts.embedTags, opts.remoteCover, !willSkip, item.coverLength == 0, let pic = item.info?.albumPicURL {
            item.phaseText = "正在下载封面…"
            do {
                remoteCover = try await CoverFetcher.fetch(pic)
            } catch {
                coverWarning = "封面下载失败（\(error.localizedDescription)），输出文件没有封面"
            }
            item.phaseText = nil
        }

        // NCM 元数据没有曲目序号，按 albumId 联网查（同一专辑只查一次）；失败不影响转换。
        var remoteTrack: TrackNumber? = nil
        var trackWarning: String? = nil
        if opts.embedTags, opts.remoteTrack, !willSkip, let albumID = item.info?.albumID, let musicID = item.info?.musicID {
            item.phaseText = "正在查询曲目序号…"
            if trackCache[albumID] == nil {
                do { trackCache[albumID] = .songs(try await TrackFetcher.fetch(albumID: albumID)) }
                catch { trackCache[albumID] = .failed(error.localizedDescription) }
            }
            if let lookup = trackCache[albumID] {
                switch lookup {
                case .songs(let songs):
                    if let t = songs[musicID] { remoteTrack = t }
                    else { trackWarning = "未查到曲目序号（网易云专辑 \(albumID)）" }
                case .failed(let reason):
                    trackWarning = "曲目序号查询失败（\(reason)），未写入曲目序号"
                }
            }
            item.phaseText = nil
        } else if opts.embedTags, opts.remoteTrack, !willSkip {
            // 元数据里没有 musicId / albumId 就无从查起
            trackWarning = "元数据里没有歌曲 / 专辑 ID，未写入曲目序号"
        }

        let result = await Task.detached(priority: .userInitiated) { () -> Result<ConversionOutcome, Error> in
            Result {
                try Converter.convert(url: url, root: root, options: opts, remoteCover: remoteCover, remoteTrack: remoteTrack) { p in
                    Task { @MainActor in
                        guard item.state == .converting else { return }
                        item.progress = p
                        item.phaseText = Self.phaseText(progress: p, item: item, options: opts, remoteCover: remoteCover)
                    }
                }
            }
        }.value
        switch result {
        case .success(.done(let out, let tagsEmbedded, let warning)):
            item.outputURL = out
            item.outputDisplay = Converter.displayPath(output: out, source: url, root: root, options: opts)
            item.progress = 1
            item.state = .done
            var notes = [warning, coverWarning, trackWarning].compactMap { $0 }
            if item.coverLength == 0, remoteCover != nil { notes.append("封面来自网络下载") }
            if remoteTrack != nil, tagsEmbedded { notes.append("曲目序号来自网易云接口") }   // 标签写入失败时序号没进文件
            item.note = notes.isEmpty ? nil : notes.joined(separator: "；")
        case .success(.skipped(let reason)):
            item.state = .skipped(reason)
        case .failure(let error):
            item.state = .failed(error.localizedDescription)
        }
    }

    /// 转换进度对应阶段说明（解密 0–85%，写标签 85–90%，校验 90–97%）
    private static func phaseText(progress p: Double, item: ConversionItem, options: ConversionOptions, remoteCover: Data?) -> String? {
        if p < 0.85 { return "正在解密 \(Int(p / 0.85 * 100))%" }
        if p < 0.9 {
            let hasCover = item.coverLength > 0 || remoteCover != nil
            if !options.embedTags || (item.coverLength == 0 && remoteCover == nil && item.metadataFailed) {
                return "正在写入文件…"
            }
            return hasCover ? "正在写入标签与封面…" : "正在写入标签…"
        }
        if p < 1 { return options.deepVerify ? "正在校验…" : "正在完成…" }
        return nil
    }

    /// 重试失败项。overwriting = 重新转换已完成 / 已跳过的项：之前生成的同名输出还在，必须覆盖，否则只会再次「已跳过」。
    /// 正在转换时直接排进当前批次。
    func retry(_ item: ConversionItem, overwriting: Bool = false) {
        item.state = .pending
        item.progress = 0
        item.note = nil
        item.overwriteOnce = overwriting
        start()
    }

    // MARK: - 列表管理

    func remove(ids: Set<UUID>) {
        items.removeAll { ids.contains($0.id) && $0.state != .converting }
    }

    /// 移除所选节点：选中的文件夹会连同其下所有文件一起移除
    func remove(selection: Set<UUID>) {
        var ids = Set<UUID>()
        for id in selection {
            if let node = node(id: id) {
                ids.formUnion(node.itemIDs)
            } else {
                ids.insert(id)
            }
        }
        remove(ids: ids)
    }

    func item(id: UUID) -> ConversionItem? {
        itemsByID[id]
    }

    func node(id: UUID) -> FileNode? {
        func find(_ nodes: [FileNode]) -> FileNode? {
            for n in nodes {
                if n.id == id { return n }
                if let found = find(n.children ?? []) { return found }
            }
            return nil
        }
        return find(nodes)
    }

    func clearFinished() {
        items.removeAll { $0.isFinished }
    }

    func revealSource(_ item: ConversionItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func revealOutput(_ item: ConversionItem) {
        guard let out = item.outputURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([out])
    }

    // MARK: - 面板

    private static var ncmType: UTType { UTType(filenameExtension: "ncm") ?? .data }

    func addFilesViaPanel() {
        let p = NSOpenPanel()
        p.canChooseDirectories = false
        p.canChooseFiles = true
        p.allowsMultipleSelection = true
        p.allowedContentTypes = [Self.ncmType]
        p.message = "选择要转换的 .ncm 文件"
        if p.runModal() == .OK { add(urls: p.urls) }
    }

    func addFolderViaPanel() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.allowsMultipleSelection = true
        p.message = "选择包含 .ncm 文件的文件夹（会递归搜索）"
        if p.runModal() == .OK { add(urls: p.urls) }
    }

    func chooseOutputFolder(completion: ((URL?) -> Void)? = nil) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.prompt = "选择"
        let chosen = p.runModal() == .OK ? p.url : nil
        options.outputFolder = chosen
        completion?(chosen)
    }

    // MARK: - 统计

    var pendingCount: Int { items.filter { $0.isPendingOrProbing }.count }
    var finishedCount: Int { items.filter { $0.isFinished }.count }
    var doneCount: Int { items.filter { $0.state == .done }.count }
    var failedCount: Int { items.filter { if case .failed = $0.state { return true }; return false }.count }
    var skippedCount: Int { items.filter { if case .skipped = $0.state { return true }; return false }.count }

    var overallProgress: Double {
        items.isEmpty ? 0 : items.reduce(0) { $0 + $1.progress } / Double(items.count)
    }

    var statusText: String {
        if items.isEmpty { return "" }
        if isRunning {
            return (stopRequested ? "正在停止… " : "正在转换… ") + "已处理 \(finishedCount) / \(items.count)"
        }
        var parts = ["已处理 \(finishedCount) / \(items.count)", "成功 \(doneCount)"]
        if skippedCount > 0 { parts.append("跳过 \(skippedCount)") }
        if failedCount > 0 { parts.append("失败 \(failedCount)") }
        if pendingCount > 0 { parts.append("等待 \(pendingCount)") }
        return parts.joined(separator: " · ")
    }

    // MARK: - 持久化

    private static func loadOptions(from defaults: UserDefaults) -> ConversionOptions {
        guard let data = defaults.data(forKey: optionsKey) else { return ConversionOptions() }
        return (try? JSONDecoder().decode(ConversionOptions.self, from: data)) ?? ConversionOptions()
    }

    private func saveOptions() {
        if let data = try? JSONEncoder().encode(options) {
            defaults.set(data, forKey: Self.optionsKey)
        }
    }
}
