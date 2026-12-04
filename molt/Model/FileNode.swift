import Foundation
import CryptoKit

/// 主列表的树形结构：所选的顶层文件夹 → 其中的子目录 → 文件。单个添加的文件（没有 root）直接挂在顶层。
struct FileNode: Identifiable, Hashable {
    enum Kind: Hashable {
        /// name：文件夹名；url：该文件夹的实际路径；itemCount：连同子目录在内的文件数；
        /// outputDisplay：预计输出的目录（显示用，如 "molt/梁博/精气神/"）
        case folder(name: String, url: URL, itemCount: Int, children: [FileNode], outputDisplay: String?)
        case file(itemID: UUID)
    }

    /// 文件夹：由「所选文件夹路径 + 子路径」生成（稳定，列表折叠状态与选择能跨刷新保持；
    /// 同一子目录通过两个不同的所选文件夹添加时也是两个节点）；文件：就是 item.id
    let id: UUID
    let kind: Kind

    var isFolder: Bool {
        if case .folder = kind { return true }
        return false
    }

    var children: [FileNode]? {
        if case .folder(_, _, _, let children, _) = kind { return children }
        return nil
    }

    var itemIDs: [UUID] {
        if case .file(let itemID) = kind { return [itemID] }
        return children?.flatMap(\.itemIDs) ?? []
    }

    // 只按 id 比较 / 哈希：不要递归比较整棵子树
    static func == (lhs: FileNode, rhs: FileNode) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    static func stableID(forPath path: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data(path.utf8)).prefix(16))
        return UUID(uuid: (bytes.removeFirst(), bytes.removeFirst(), bytes.removeFirst(), bytes.removeFirst(),
                           bytes.removeFirst(), bytes.removeFirst(), bytes.removeFirst(), bytes.removeFirst(),
                           bytes.removeFirst(), bytes.removeFirst(), bytes.removeFirst(), bytes.removeFirst(),
                           bytes.removeFirst(), bytes.removeFirst(), bytes.removeFirst(), bytes.removeFirst()))
    }
}

/// 从任务列表构建树。任务已按路径排序，这里按首次出现的顺序保留顶层节点。
enum FileTreeBuilder {
    private final class Builder {
        var folders: [String: Builder] = [:]
        var folderOrder: [String] = []
        var files: [ConversionItem] = []
        var count = 0

        func folder(_ name: String) -> Builder {
            if let b = folders[name] { return b }
            let b = Builder()
            folders[name] = b
            folderOrder.append(name)
            return b
        }
    }

    @MainActor
    static func build(items: [ConversionItem], options: ConversionOptions) -> [FileNode] {
        var top: [(builder: Builder, root: URL)] = []
        var topByRoot: [String: Int] = [:]
        var singles: [ConversionItem] = []

        for item in items {
            guard let root = item.root else {
                singles.append(item)
                continue
            }
            let key = root.standardizedFileURL.path
            let builder: Builder
            if let i = topByRoot[key] {
                builder = top[i].builder
            } else {
                builder = Builder()
                topByRoot[key] = top.count
                top.append((builder, root))
            }
            let components = Converter.relativeDirectory(of: item.url, from: root)?
                .split(separator: "/").map(String.init) ?? []
            // 沿途的每一层都 +1
            var chain = builder
            chain.count += 1
            for component in components {
                chain = chain.folder(component)
                chain.count += 1
            }
            chain.files.append(item)
        }

        // 顶层按首次出现的顺序输出，文件夹与单个文件交错
        var nodes: [FileNode] = []
        var emitted = Set<String>()
        var singleIndex = 0
        for item in items {
            if let root = item.root {
                let key = root.standardizedFileURL.path
                if !emitted.contains(key) {
                    emitted.insert(key)
                    let t = top[topByRoot[key]!]
                    nodes.append(makeNode(builder: t.builder, name: t.root.lastPathComponent, path: t.root.path,
                                          relative: "", root: t.root, options: options))
                }
            } else if singleIndex < singles.count, singles[singleIndex] === item {
                nodes.append(FileNode(id: item.id, kind: .file(itemID: item.id)))
                singleIndex += 1
            }
        }
        return nodes
    }

    private static func makeNode(builder: Builder, name: String, path: String, relative: String, root: URL,
                                 options: ConversionOptions) -> FileNode {
        var children: [FileNode] = []
        for f in builder.folderOrder {
            let sub = builder.folders[f]!
            let subRel = relative.isEmpty ? f : relative + "/" + f
            children.append(makeNode(builder: sub, name: f, path: path + "/" + f, relative: subRel, root: root, options: options))
        }
        // 子目录在前、文件在后（访达习惯相反，但文件多时目录更容易找到）
        for item in builder.files {
            children.append(FileNode(id: item.id, kind: .file(itemID: item.id)))
        }
        return FileNode(id: FileNode.stableID(forPath: root.path + "\u{1}" + relative),
                        kind: .folder(name: name, url: URL(fileURLWithPath: path, isDirectory: true),
                                      itemCount: builder.count, children: children,
                                      outputDisplay: Converter.displayDirectory(relative: relative, root: root, options: options)))
    }
}
