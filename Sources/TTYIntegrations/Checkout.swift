import Foundation

/// One working tree of a repository: the main checkout, or a linked
/// worktree beside it.
///
/// Read from git's own files, never by running git: which checkout each
/// pane is in is asked on the beat, and a subprocess per pane per second
/// is a fork storm.
public struct Checkout: Sendable, Equatable {
    /// The top of the working tree, as a real path.
    public var root: String
    /// The git folder every worktree of the repository shares, as a real
    /// path: what says two checkouts are the same repository.
    public var common: String
    /// A linked worktree's name; nil for the main checkout.
    public var worktree: String?
    /// The branch checked out, or a short commit when HEAD is detached.
    public var branch: String?

    /// How many linked worktrees are read. A folder holding more than this
    /// is not one anyone reads as a list.
    static let limit = 200

    /// The checkout `directory` is in, or nil outside a repository. The
    /// innermost one, since a worktree is often kept inside the repository
    /// it belongs to.
    public static func containing(_ directory: String) -> Checkout? {
        var current = URL(fileURLWithPath: directory).standardizedFileURL
        for _ in 0..<64 {
            if let git = GitRepository.gitDirectory(of: current.path) {
                return read(root: realPath(current.path), git: realPath(git))
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { return nil }
            current = parent
        }
        return nil
    }

    /// Every checkout of the repository `checkout` belongs to: the main one
    /// first, then the linked worktrees by name. One whose folder is gone
    /// is left out; git keeps its record until it is pruned.
    public static func all(of checkout: Checkout) -> [Checkout] {
        var found: [Checkout] = []
        if checkout.worktree == nil {
            found.append(checkout)
        } else if let root = mainRoot(common: checkout.common), let main = read(root: root, git: checkout.common) {
            found.append(main)
        }
        let records = checkout.common + "/worktrees"
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: records)) ?? []).sorted().prefix(limit)
        let linked = names.compactMap { name -> Checkout? in
            let git = records + "/" + name
            guard let pointer = GitRepository.contents(git + "/gitdir"), !pointer.isEmpty else { return nil }
            // The worktree's own `.git` file; relative to the record when
            // the repository keeps relative paths.
            let dotGit = pointer.hasPrefix("/") ? pointer : (git as NSString).appendingPathComponent(pointer)
            guard FileManager.default.fileExists(atPath: dotGit) else { return nil }
            return read(root: realPath((dotGit as NSString).deletingLastPathComponent), git: git)
        }
        return found + linked.sorted { ($0.worktree ?? "", $0.root) < ($1.worktree ?? "", $1.root) }
    }

    /// The repository's name: its main checkout's folder.
    public var repository: String {
        let main = worktree == nil ? root : Self.mainRoot(common: common) ?? common
        return (main as NSString).lastPathComponent
    }

    /// The commit checked out, in full: it moves when something is
    /// committed.
    public static func head(of root: String) -> String? {
        guard let git = GitRepository.gitDirectory(of: root), let text = GitRepository.contents(git + "/HEAD")
        else { return nil }
        guard text.hasPrefix("ref: ") else { return text }
        return GitRepository.resolve(
            String(text.dropFirst(5)), in: git, common: GitRepository.commonDirectory(of: git))
    }

    private static func read(root: String, git: String) -> Checkout? {
        guard let head = GitRepository.contents(git + "/HEAD") else { return nil }
        let common = realPath(GitRepository.commonDirectory(of: git))
        let branch =
            head.hasPrefix("ref: refs/heads/")
            ? String(head.dropFirst("ref: refs/heads/".count)) : head.isEmpty ? nil : String(head.prefix(7))
        // Only a linked worktree's git folder names another as common; a
        // submodule's `.git` is a file too, but the repository is its own.
        let linked = common != git
        return Checkout(
            root: root, common: common, worktree: linked ? name(of: root, common: common) : nil, branch: branch)
    }

    /// A worktree is known by its folder's name. Some tools name the folder
    /// for the repository and the one above it for the tree, and then the
    /// one above is what tells two apart.
    private static func name(of root: String, common: String) -> String {
        let folder = (root as NSString).lastPathComponent
        guard let main = mainRoot(common: common), (main as NSString).lastPathComponent == folder else { return folder }
        let above = ((root as NSString).deletingLastPathComponent as NSString).lastPathComponent
        return above.isEmpty || above == "/" ? folder : above
    }

    /// The main checkout's folder, from the shared git folder. A bare
    /// repository has none.
    private static func mainRoot(common: String) -> String? {
        let config = GitConfig(GitRepository.contents(common + "/config") ?? "")
        if config.value(section: "core", name: "", key: "bare")?.lowercased() == "true" { return nil }
        if let worktree = config.value(section: "core", name: "", key: "worktree") {
            return realPath(
                worktree.hasPrefix("/") ? worktree : (common as NSString).appendingPathComponent(worktree))
        }
        return (common as NSString).lastPathComponent == ".git" ? (common as NSString).deletingLastPathComponent : nil
    }

    private static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
