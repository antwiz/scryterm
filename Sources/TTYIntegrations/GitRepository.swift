import Foundation

/// What CI needs to know about a repository, read from `.git` directly:
/// the branch, the commit it points at, the remote, and the commit the
/// remote last heard of. No subprocess -- this is read on the beat, and a
/// `git` per pane per second is a fork storm.
public struct GitRepository: Sendable, Equatable {
    public var root: String
    public var branch: String?
    /// The commit checked out, in full.
    public var head: String?
    public var remote: Remote?
    /// What `refs/remotes/<remote>/<branch>` points at: it moves when the
    /// user pushes, which is the moment to ask CI again.
    public var pushed: String?
    public var systems: [CISystem]

    /// Reads it, or nil when `root` holds no `.git`.
    public static func read(root: String) -> GitRepository? {
        guard let gitDirectory = gitDirectory(of: root) else { return nil }
        let common = commonDirectory(of: gitDirectory)
        let headText = contents(gitDirectory + "/HEAD")
        var branch: String?
        var head: String?
        if let headText, headText.hasPrefix("ref: ") {
            let ref = String(headText.dropFirst(5))
            if ref.hasPrefix("refs/heads/") { branch = String(ref.dropFirst("refs/heads/".count)) }
            head = resolve(ref, in: gitDirectory, common: common)
        } else if let headText, headText.count >= 40 {
            head = headText
        }
        let config = GitConfig(contents(common + "/config") ?? "")
        let remoteName = branch.flatMap { config.value(section: "branch", name: $0, key: "remote") } ?? "origin"
        let remote = config.value(section: "remote", name: remoteName, key: "url").flatMap(Remote.init(url:))
        let pushed = branch.flatMap { resolve("refs/remotes/\(remoteName)/\($0)", in: gitDirectory, common: common) }
        return GitRepository(
            root: root, branch: branch, head: head, remote: remote, pushed: pushed, systems: CISystem.detect(in: root))
    }

    /// `.git` is a folder, or for a worktree or submodule a file naming
    /// one (`gitdir: …`).
    static func gitDirectory(of root: String) -> String? {
        let dotGit = root + "/.git"
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit, isDirectory: &isDirectory) else { return nil }
        if isDirectory.boolValue { return dotGit }
        guard let line = contents(dotGit), line.hasPrefix("gitdir: ") else { return nil }
        let target = String(line.dropFirst(8))
        return target.hasPrefix("/") ? target : (root as NSString).appendingPathComponent(target)
    }

    /// A worktree keeps its HEAD to itself and shares refs and config with
    /// the main repository, which `commondir` names.
    static func commonDirectory(of gitDirectory: String) -> String {
        guard let common = contents(gitDirectory + "/commondir") else { return gitDirectory }
        return common.hasPrefix("/")
            ? common : ((gitDirectory as NSString).appendingPathComponent(common) as NSString).standardizingPath
    }

    /// A ref to its commit: a loose file first, then `packed-refs`.
    static func resolve(_ ref: String, in gitDirectory: String, common: String) -> String? {
        for folder in [gitDirectory, common] {
            if let sha = contents(folder + "/" + ref), sha.count >= 40, !sha.hasPrefix("ref:") { return sha }
        }
        guard let packed = contents(common + "/packed-refs") else { return nil }
        for line in packed.split(separator: "\n") where !line.hasPrefix("#") && !line.hasPrefix("^") {
            let parts = line.split(separator: " ", maxSplits: 1)
            if parts.count == 2, parts[1] == ref { return String(parts[0]) }
        }
        return nil
    }

    static func contents(_ path: String) -> String? {
        // Small files only: a HEAD, a ref, a config. Anything bigger is
        // not what it claims to be.
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 1 << 20) else { return nil }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The few lines of `.git/config` CI reads: `[remote "origin"] url` and
/// `[branch "main"] remote`.
struct GitConfig {
    private var values: [String: String] = [:]

    init(_ text: String) {
        var section = ""
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") || line.hasPrefix(";") || line.isEmpty { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                // [remote "origin"] → remote.origin
                let inner = line.dropFirst().dropLast()
                let parts = inner.split(separator: " ", maxSplits: 1)
                let name = parts.count > 1 ? parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")) : ""
                section = parts[0].lowercased() + "." + name
                continue
            }
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            values[section + "." + key] = value
        }
    }

    func value(section: String, name: String, key: String) -> String? {
        values[section.lowercased() + "." + name + "." + key.lowercased()]
    }
}

/// A git remote's address, in any of git's three spellings.
public struct Remote: Sendable, Equatable {
    public var host: String
    /// `owner/repo`, or a GitLab `group/subgroup/repo`, without `.git`.
    public var path: String

    public init?(url: String) {
        var rest = url.trimmingCharacters(in: .whitespaces)
        var host: String
        if let scheme = rest.range(of: "://") {
            // ssh://git@host:22/o/r.git, https://user@host/o/r.git
            rest = String(rest[scheme.upperBound...])
            guard let slash = rest.firstIndex(of: "/") else { return nil }
            host = String(rest[..<slash])
            rest = String(rest[rest.index(after: slash)...])
            if let at = host.lastIndex(of: "@") { host = String(host[host.index(after: at)...]) }
            if let colon = host.firstIndex(of: ":") { host = String(host[..<colon]) }
        } else if let colon = rest.firstIndex(of: ":"), !rest.hasPrefix("/") {
            // git@host:o/r.git
            host = String(rest[..<colon])
            rest = String(rest[rest.index(after: colon)...])
            if let at = host.lastIndex(of: "@") { host = String(host[host.index(after: at)...]) }
        } else {
            return nil
        }
        rest = rest.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if rest.hasSuffix(".git") { rest.removeLast(4) }
        guard !host.isEmpty, rest.split(separator: "/").count >= 2,
            host.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" })
        else { return nil }
        self.host = host.lowercased()
        self.path = rest
    }
}

/// The CI systems a repository is set up for, told by the files they read.
/// Only presence is checked, never contents: a CI file is untrusted YAML,
/// and its presence is all detection needs.
public enum CISystem: String, Sendable, CaseIterable {
    case githubActions, gitlabCI, circleCI, bitbucket, azure, buildkite, jenkins, travis, drone, woodpecker

    public var name: String {
        switch self {
        case .githubActions: "GitHub Actions"
        case .gitlabCI: "GitLab CI"
        case .circleCI: "CircleCI"
        case .bitbucket: "Bitbucket Pipelines"
        case .azure: "Azure Pipelines"
        case .buildkite: "Buildkite"
        case .jenkins: "Jenkins"
        case .travis: "Travis CI"
        case .drone: "Drone"
        case .woodpecker: "Woodpecker"
        }
    }

    static let markers: [(String, CISystem)] = [
        (".github/workflows", .githubActions), (".gitlab-ci.yml", .gitlabCI), (".circleci/config.yml", .circleCI),
        ("bitbucket-pipelines.yml", .bitbucket), ("azure-pipelines.yml", .azure), (".buildkite", .buildkite),
        ("Jenkinsfile", .jenkins), (".travis.yml", .travis), (".drone.yml", .drone), (".woodpecker.yml", .woodpecker),
        (".woodpecker", .woodpecker),
    ]

    public static func detect(in root: String) -> [CISystem] {
        let fm = FileManager.default
        var found: [CISystem] = []
        for (marker, system) in markers where !found.contains(system) {
            if marker == ".github/workflows" {
                let files = (try? fm.contentsOfDirectory(atPath: root + "/" + marker)) ?? []
                if files.contains(where: { $0.hasSuffix(".yml") || $0.hasSuffix(".yaml") }) { found.append(system) }
            } else if fm.fileExists(atPath: root + "/" + marker) {
                found.append(system)
            }
        }
        return found
    }
}
