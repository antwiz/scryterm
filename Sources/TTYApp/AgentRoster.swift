import AppKit
import TTYAttention

/// Every agent running in any pane of any window, each with a colour of its
/// own: the swatch on its tab, and the light on the rows it writes in the
/// changes panel's tree. The colour is the whole link between the two.
///
/// Colours belong to an agent, not to a kind of agent, so two Claude
/// sessions in one repository are told apart. A colour is held for as long
/// as its agent runs and then goes back for the next one; the lowest free
/// one is handed out first, so a lone agent always has the same colour.
@MainActor
final class AgentRoster {
    static let shared = AgentRoster()

    struct Member: Equatable {
        /// Never reused while the app runs, so a write recorded for an
        /// agent that has gone is not drawn in its successor's colour.
        let serial: Int
        /// Which of the palette's agent colours.
        let slot: Int
    }

    private struct Entry {
        weak var pane: AnyObject?
        let member: Member
        var present: () -> Bool
    }

    private var entries: [Entry] = []
    private var nextSerial = 1

    /// The member for the agent in `pane`, enrolled the first time it is
    /// seen; nil when no agent runs there, which also lets its colour go.
    func member(for pane: AnyObject, present: @escaping () -> Bool) -> Member? {
        prune()
        if let entry = entries.first(where: { $0.pane === pane }) { return entry.member }
        guard present() else { return nil }
        let taken = Set(entries.map(\.member.slot))
        let slot = (0...).first { !taken.contains($0) }!
        let member = Member(serial: nextSerial, slot: slot)
        nextSerial += 1
        entries.append(Entry(pane: pane, member: member, present: present))
        return member
    }

    /// The agents running now, with their panes.
    func live() -> [(pane: AnyObject, member: Member)] {
        prune()
        return entries.compactMap { entry in entry.pane.map { ($0, entry.member) } }
    }

    private func prune() {
        entries.removeAll { $0.pane == nil || !$0.present() }
    }

    /// The agent in a terminal pane.
    func member(for view: TerminalView) -> Member? {
        member(for: view) { [weak view] in view?.attention.agent != nil }
    }

    /// A mark for an agent, short enough to sit on a row: Claude's spark,
    /// Codex's prompt, pi's letter.
    static func glyph(for app: String) -> String {
        switch app {
        case "claude-code", "claude": "✳"
        case "codex": ">_"
        case "pi": "π"
        case "opencode": "◇"
        case "gemini": "✦"
        case "": "•"
        default: String(app.prefix(1)).uppercased()
        }
    }
}
