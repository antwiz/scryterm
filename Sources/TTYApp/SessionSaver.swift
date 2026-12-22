import Foundation
import TTYSession

/// Saves the session while the app runs, so a crash or a power cut costs a
/// little scrollback instead of everything since the last quit.
///
/// What is open is looked at on the main thread, which is a few reads per
/// pane; scrollback is read and written on a queue of the saver's own. A
/// pane's scrollback is written again only when it printed something, and no
/// more than once in ``historyInterval``: an agent at work prints all day.
@MainActor
public final class SessionSaver {
    /// How often to look for something to save. Layout, folders and
    /// conversations go in at this pace.
    public nonisolated static let interval: TimeInterval = 15
    /// The least time between two writes of one pane's scrollback.
    nonisolated static let historyInterval: TimeInterval = 60
    /// The most rows of a pane's scrollback read while it is in use. A quit
    /// reads all of it.
    nonisolated static let historyRows = 5_000

    private let store: SessionStore
    private let writer: Writer
    private let queue = DispatchQueue(label: "scry.session-saver", qos: .utility)

    public init(store: SessionStore) {
        self.store = store
        writer = Writer(store: store)
    }

    /// Saves what changed since the last save, if anything did, and returns
    /// before it is written.
    public func save(_ windows: [TerminalWindow], keepingHistory: Bool, now: Date = Date()) {
        let (archive, panes) = snapshot(windows, keepingHistory: keepingHistory)
        queue.async { [writer] in writer.save(archive, panes: panes, now: now) }
    }

    /// Saves everything, as the app quits, and returns once it is written.
    /// Whatever was being saved finishes first, so it cannot land on top.
    public func finish(_ windows: [TerminalWindow], keepingHistory: Bool, now: Date = Date()) {
        let (archive, panes) = snapshot(windows, keepingHistory: keepingHistory)
        queue.sync { [writer] in writer.finish(archive, panes: panes, now: now) }
    }

    /// Forgets the session, after whatever is being saved.
    public func clear() {
        queue.sync { [writer] in writer.clear() }
    }

    /// Waits for what is being saved, for a test.
    func wait() { queue.sync {} }

    private func snapshot(
        _ windows: [TerminalWindow], keepingHistory: Bool
    ) -> (SessionArchive, [PaneHistory]) {
        var panes: [PaneHistory] = []
        let archive = SessionArchive(windows) { view in
            guard keepingHistory else { return nil }
            panes.append(
                PaneHistory(
                    name: view.historyName, session: view.session, generation: view.session.outputGeneration))
            return view.historyName
        }
        return (archive, panes)
    }
}

/// A pane's scrollback, not read yet.
private struct PaneHistory: Sendable {
    var name: String
    var session: TerminalSession
    /// Taken before reading, so output during the read is saved next time.
    var generation: Int
}

/// The saver's work on its queue, which is what guards this state.
private final class Writer: @unchecked Sendable {
    private let store: SessionStore
    private var written: SessionArchive?
    private var histories: [String: (generation: Int, at: Date)] = [:]

    init(store: SessionStore) { self.store = store }

    func save(_ archive: SessionArchive, panes: [PaneHistory], now: Date) {
        var read: [String: [UInt8]] = [:]
        var stored: [String: (generation: Int, at: Date)] = [:]
        for pane in panes {
            let last = histories[pane.name]
            if let last {
                stored[pane.name] = last
                if last.generation == pane.generation
                    || now.timeIntervalSince(last.at) < SessionSaver.historyInterval
                {
                    continue
                }
            }
            guard let bytes = Self.recent(pane.session, hasEarlier: last != nil) else { continue }
            read[pane.name] = bytes
            stored[pane.name] = (pane.generation, now)
        }
        if archive == written, read.isEmpty { return }
        write(archive, finished: false, read: read, stored: stored, now: now)
    }

    func finish(_ archive: SessionArchive, panes: [PaneHistory], now: Date) {
        var read: [String: [UInt8]] = [:]
        for pane in panes { read[pane.name] = SessionArchive.history(of: pane.session) }
        write(archive, finished: true, read: read, stored: [:], now: now)
    }

    func clear() {
        store.clear()
        written = nil
        histories = [:]
    }

    private func write(
        _ archive: SessionArchive, finished: Bool, read: [String: [UInt8]],
        stored: [String: (generation: Int, at: Date)], now: Date
    ) {
        var stamped = archive
        stamped.saved = now
        stamped.finished = finished
        do {
            try store.save(stamped, histories: read, keeping: stored.keys.filter { read[$0] == nil })
            written = archive
            histories = stored
        } catch {
            NSLog("could not save the session: \(error)")
        }
    }

    /// The end of a pane's scrollback. Under a full-screen program the
    /// shell's history stands still, and reading it means copying the whole
    /// terminal, so that is done only when none of it was saved before.
    private static func recent(_ session: TerminalSession, hasEarlier: Bool) -> [UInt8]? {
        let bytes = session.withTerminal { terminal -> [UInt8]? in
            if let recent = try? terminal.recentHistory(rows: SessionSaver.historyRows) { return recent }
            return hasEarlier ? nil : try? terminal.primaryScreenHistory()
        }
        session.noteHistoryRead()
        return bytes.map { SessionArchive.trimmed($0, to: SessionArchive.historyLimit) }
    }
}
