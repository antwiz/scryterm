import Foundation

/// A repository's files as folders of folders, for drawing as the file
/// tree an editor shows -- so that a change appears *where* it is in the
/// project, among the files that did not change.
///
/// Built from paths alone; what changed is laid over it when drawn. Nodes
/// live in one array and refer to their children by index, so the tree is
/// a plain value to hand from the queue git runs on to the main thread.
public struct FileTree: Sendable, Equatable {
    public struct Node: Sendable, Equatable {
        public var name: String
        /// Relative to the repository's root; empty for the root itself.
        public var path: String
        public var isDirectory: Bool
        public var children: [Int]
    }

    /// One line of the tree as shown: a node, and how deep it sits.
    public struct Row: Sendable, Equatable {
        public var node: Int
        public var depth: Int
    }

    /// The root is node 0, and is not itself a row.
    public private(set) var nodes: [Node]

    /// Paths beyond this many are left out. A tree of a monorepo's hundred
    /// thousand files is not something anyone scrolls, and every one of
    /// them is a string built on each rebuild. Changed files are always in.
    public static let limit = 50_000

    public init<S: Sequence>(paths: S) where S.Element == String {
        nodes = [Node(name: "", path: "", isDirectory: true, children: [])]
        var index: [String: Int] = ["": 0]
        for path in paths where index[path] == nil {
            let parts = path.split(separator: "/", omittingEmptySubsequences: true)
            var parent = 0
            var prefix = ""
            for (offset, part) in parts.enumerated() {
                prefix = prefix.isEmpty ? String(part) : prefix + "/" + part
                if let existing = index[prefix] {
                    parent = existing
                    // A file that was deleted and is now a folder's name.
                    if offset < parts.count - 1 { nodes[existing].isDirectory = true }
                    continue
                }
                nodes.append(
                    Node(name: String(part), path: prefix, isDirectory: offset < parts.count - 1, children: []))
                let id = nodes.count - 1
                nodes[parent].children.append(id)
                index[prefix] = id
                parent = id
            }
        }
        // Folders first, then by name, as editors and the Finder list them.
        let names = nodes.map { ($0.isDirectory, $0.name.lowercased(), $0.name) }
        for id in nodes.indices where !nodes[id].children.isEmpty {
            nodes[id].children.sort { a, b in
                let x = names[a]
                let y = names[b]
                if x.0 != y.0 { return x.0 }
                if x.1 != y.1 { return x.1 < y.1 }
                return x.2 < y.2
            }
        }
    }

    /// The rows shown, top to bottom, opening a folder only when asked to.
    public func rows(isExpanded: (Node) -> Bool) -> [Row] {
        var rows: [Row] = []
        func visit(_ id: Int, depth: Int) {
            for child in nodes[id].children {
                rows.append(Row(node: child, depth: depth))
                if nodes[child].isDirectory, isExpanded(nodes[child]) { visit(child, depth: depth + 1) }
            }
        }
        visit(0, depth: 0)
        return rows
    }

    /// The folders holding `path`, outermost first: `a`, `a/b` for
    /// `a/b/c.swift`.
    public static func ancestors(of path: String) -> [String] {
        var result: [String] = []
        var prefix = ""
        for part in path.split(separator: "/").dropLast() {
            prefix = prefix.isEmpty ? String(part) : prefix + "/" + part
            result.append(prefix)
        }
        return result
    }
}
