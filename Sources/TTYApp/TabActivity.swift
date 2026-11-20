import CoreGraphics
import Foundation
import TTYAttention
import TTYPanes

/// What one tab is doing, pane by pane: what the activity card draws.
///
/// A value built on demand from what the app already knows -- each pane's
/// attention, its foreground process, its directory -- so the card asks
/// nothing of a program and runs nothing. It is built only while the card
/// is open: words about state appear when asked for, never at rest.
public struct TabActivity: Equatable, Sendable {
    public struct Pane: Equatable, Sendable {
        /// Where the pane sits in its tab, in a unit square, so the card can
        /// draw the arrangement at any size.
        public var frame: CGRect
        public var mood: PaneAttention.Mood
        public var focused: Bool
        /// Who is doing it: the agent, the command, the program.
        public var what: String
        /// Where it stands, in a word or two.
        public var state: String
        /// When the current phase began, on the uptime clock, for elapsed time.
        public var since: Double?
        public var progress: Double?
        /// The folder and branch.
        public var place: String?
        /// Why it wants the user, when it does.
        public var why: String?
    }

    public var title: String
    public var mood: PaneAttention.Mood
    public var panes: [Pane]

    /// Who and what, from a pane's attention and its foreground program.
    ///
    /// The order is the mood's: an agent outranks the command it runs in, a
    /// program blocked on the user outranks one merely running, and a shell
    /// with nothing in front is idle.
    static func describe(
        _ attention: PaneAttention, program: String?
    ) -> (what: String, state: String, since: Double?) {
        if let agent = attention.agent {
            let state =
                switch agent.phase {
                case .ready: "ready"
                case .working: "working"
                case .waiting: "waiting on you"
                case .replied: "replied"
                case .failed: "stopped with an error"
                }
            return (agent.name, state, agent.since)
        }
        let command = attention.runningCommand.flatMap { $0.isEmpty ? nil : $0 }
        if attention.isBlocked {
            return (command ?? program ?? "A program", "waiting on you", attention.commandStarted)
        }
        if let command { return (command, "running", attention.commandStarted) }
        if let program { return (program, "running", nil) }
        if let code = attention.lastExitCode {
            let last = attention.lastCommand.flatMap { $0.isEmpty ? nil : $0 } ?? "Last command"
            return (last, code == 0 ? "finished" : "exited \(code)", nil)
        }
        return ("Shell", "idle", nil)
    }

    /// Each leaf's place in a unit square, in the tree's order.
    static func unitFrames<Leaf>(of tree: SplitTree<Leaf>) -> [(Leaf, CGRect)] {
        // Laid out large and scaled down: layout snaps to whole points.
        let side: CGFloat = 1000
        return tree.layout(in: CGRect(x: 0, y: 0, width: side, height: side), dividerThickness: 0).panes.map {
            let f = $0.frame
            return ($0.leaf, CGRect(x: f.minX / side, y: f.minY / side, width: f.width / side, height: f.height / side))
        }
    }
}

extension TabActivity {
    /// The activity of one tab's panes.
    @MainActor
    static func gather(title: String, panes: PaneContainerView, branches: inout BranchCache) -> TabActivity {
        var rows: [Pane] = []
        for (leaf, frame) in unitFrames(of: panes.tree) {
            guard let view = panes.view(for: leaf) else { continue }
            let attention = view.attention
            let (what, state, since) = describe(attention, program: view.runningProgram)
            var place: String?
            if let directory = view.currentDirectory {
                let folder = TabDetails.abbreviate(directory)
                place = branches.branch(for: directory).map { "\(folder) · \($0)" } ?? folder
            }
            let mood = attention.mood
            let why = mood == .idle ? nil : attention.summary
            rows.append(
                Pane(
                    frame: frame, mood: mood, focused: leaf == panes.focused,
                    // All of it is program text, or made from it.
                    what: Untrusted.text(what, limit: 80),
                    state: state, since: since,
                    progress: attention.progress?.fraction,
                    place: place.map { Untrusted.text($0, limit: 160) },
                    why: why.map { Untrusted.text($0, limit: 200) }.flatMap { $0.isEmpty ? nil : $0 }
                ))
        }
        return TabActivity(title: Untrusted.text(title, limit: 80), mood: panes.mood, panes: rows)
    }
}
