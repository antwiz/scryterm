import AppKit
import TTYApp
import TTYAttention
import TTYControl
import TTYPanes

/// What `scry-ctl` can ask of the app, over its control socket.
///
/// Answered on the main actor, where the windows live. Who may ask is the
/// `control` setting: by default only programs running in this app's panes
/// -- a shell, an agent, a command an agent ran -- so a script elsewhere on
/// the machine cannot type into a terminal it was never in.
extension AppDelegate {
    func startControl() {
        guard effective.control != .off else { return }
        ControlSocket.removeStale()
        let path = ControlSocket.path()
        let server = ControlServer(path: path) { request, peer in
            await request.answered {
                await MainActor.run {
                    guard let delegate = NSApp.delegate as? AppDelegate else { return .failure("shutting down") }
                    return delegate.answer(request, from: peer)
                }
            }
        }
        do {
            try server.start()
            controlServer = server
            factory?.controlSocket = path
        } catch {
            FileHandle.standardError.write(Data("control: \(error)\n".utf8))
        }
    }

    func answer(_ request: ControlRequest, from peer: pid_t) -> ControlResponse {
        guard authorizes(peer) else {
            return .failure("only programs running in a Scry pane may control it (control = all allows any)")
        }
        if request.command == .list { return ControlResponse(panes: paneInfo()) }
        if request.command == .companion { return companion(request, from: peer) }
        if request.command == .wrote { return wrote(request, from: peer) }
        guard let (window, panes, view) = locate(request.pane) else {
            return .failure(request.pane.map { "no pane \($0)" } ?? "no pane to act on")
        }

        // A companion is the user's keyboard alone: nothing typed into it,
        // nothing closing it, and its text read only through `companion`,
        // which filters it.
        if view.isCompanion {
            switch request.command {
            case .send: return .failure("pane \(view.controlID ?? "?") is a companion: only the user types into it")
            case .close: return .failure("pane \(view.controlID ?? "?") is a companion: only the user closes it")
            case .read:
                return .failure("pane \(view.controlID ?? "?") is a companion: read it with `scry-ctl companion`")
            default: break
            }
        }

        switch request.command {
        case .list, .companion, .wrote:
            return ControlResponse(panes: paneInfo())

        case .split:
            // The new pane opens beside the one named, and focus stays where
            // it was: an agent starting tests should not take the keyboard.
            let previous = panes.focusedView
            panes.focus(view)
            let axis: SplitTree<PaneContainerView.PaneID>.Axis = request.direction == "down" ? .vertical : .horizontal
            guard panes.splitFocused(axis: axis, directory: request.directory),
                let created = panes.focusedView, created !== view
            else { return .failure("could not split") }
            if let previous { panes.focus(previous) }
            created.openedBy = opener(of: peer)
            run(request.run, in: created)
            return ControlResponse(pane: created.controlID)

        case .tab:
            guard
                let created = window.host.openTab(
                    directory: request.directory, select: false, openedBy: opener(of: peer))
            else {
                return .failure("could not open a tab")
            }
            run(request.run, in: created)
            return ControlResponse(pane: created.controlID)

        case .send:
            guard let text = request.text, !text.isEmpty else { return .failure("nothing to send") }
            do { try view.session.send(text) } catch { return .failure("could not write to the pane: \(error)") }
            view.noteTyped(text)
            return ControlResponse(pane: view.controlID)

        case .read:
            let text = view.session.withTerminal { try? $0.text() } ?? ""
            // The text is the whole scrollback, read back uncompressed.
            view.session.noteHistoryRead()
            return ControlResponse(
                pane: view.controlID, text: request.selection(of: text, visibleRows: view.session.size.rows))

        case .wait:
            let mood = view.restingMood() ?? .working
            // How a companion's commands end is told only by `companion`,
            // which decides what of them is shared.
            let ended = mood == .working || view.isCompanion ? nil : view.attention.lastExitCode
            return ControlResponse(pane: view.controlID, mood: mood.rawValue, exitCode: ended)

        case .ci, .ports, .containers:
            guard let report = window.report(request.command.rawValue, for: view) else {
                return .failure("nothing known yet")
            }
            return ControlResponse(pane: view.controlID, text: report)

        case .focus:
            NSApp.activate(ignoringOtherApps: true)
            window.reveal(view)
            return ControlResponse(pane: view.controlID)

        case .close:
            panes.close(view)
            return ControlResponse(pane: view.controlID)
        }
    }

    /// The commands run in the companion of the asking program's tab. The
    /// tab is the one the program runs in, from the socket's peer, never a
    /// pane the request names: a companion is read by its own tab's agents.
    /// Only a program outside every pane, which `control = all` allows,
    /// goes by the request.
    private func companion(_ request: ControlRequest, from peer: pid_t) -> ControlResponse {
        let tab: PaneContainerView
        if let asking = opener(of: peer) {
            guard let found = everyPane.first(where: { $0.view === asking })?.panes else {
                return .failure("no pane to act on")
            }
            tab = found
        } else if let (_, panes, _) = locate(request.pane) {
            tab = panes
        } else {
            return .failure(request.pane.map { "no pane \($0)" } ?? "no pane to act on")
        }
        guard let companion = tab.companion else {
            return .failure(
                "this tab has no companion pane; the user makes one with Panes › New Companion Pane")
        }
        let shared: [SharedCommand]
        do {
            shared = try companion.companionCommands(count: request.count ?? 5, failedOnly: request.failed == true)
        } catch {
            return .failure(error.description)
        }
        let stamp = ISO8601DateFormatter()
        return ControlResponse(
            pane: companion.controlID,
            commands: shared.map { entry in
                let command = entry.command
                return CompanionCommand(
                    serial: command.serial, command: command.line, directory: command.directory,
                    started: stamp.string(from: command.started), finished: command.finished.map(stamp.string(from:)),
                    exitCode: command.exitCode, output: command.output,
                    truncated: command.outputTruncated ? true : nil, withheld: entry.withheld)
            })
    }

    /// Files an agent says it wrote. Whose they are comes from the socket's
    /// peer, never the request: a program can only speak for the pane it
    /// runs in.
    private func wrote(_ request: ControlRequest, from peer: pid_t) -> ControlResponse {
        guard let view = opener(of: peer) else { return .failure("not running in a Scry pane") }
        guard let paths = request.paths, !paths.isEmpty else { return .failure("no files named") }
        for path in paths.prefix(100) { view.reportWrite(path) }
        return ControlResponse(pane: view.controlID)
    }

    private func run(_ command: String?, in view: TerminalView) {
        guard let command, !command.isEmpty else { return }
        view.send(afterPrompt: command)
    }

    /// Whether `peer` may control the app: anyone of this user's, with
    /// `control = all`; otherwise only a pane's program or its descendants.
    private func authorizes(_ peer: pid_t) -> Bool {
        switch effective.control {
        case .off: return false
        case .all: return true
        case .panes:
            let roots = Set(everyPane.map { $0.view.session.process.pid })
            return ProcessAncestry.descends(peer, from: roots)
        }
    }

    /// The pane whose program, or one of its descendants, sent a request:
    /// what a split or tab it asks for is filed under. Nil for a request
    /// from outside every pane, which `control = all` allows.
    private func opener(of peer: pid_t) -> TerminalView? {
        let panes = everyPane.map(\.view)
        guard let root = ProcessAncestry.root(of: peer, among: Set(panes.map { $0.session.process.pid })) else {
            return nil
        }
        return panes.first { $0.session.process.pid == root }
    }

    /// Every pane, with where it is: window, tab and container.
    private var everyPane:
        [(window: TerminalWindow, windowIndex: Int, tab: Int, panes: PaneContainerView, view: TerminalView)]
    {
        var found: [(TerminalWindow, Int, Int, PaneContainerView, TerminalView)] = []
        for (windowIndex, window) in allWindows.enumerated() {
            for (tab, panes) in window.host.allPanes.enumerated() {
                for leaf in panes.tree.leaves {
                    if let view = panes.view(for: leaf) { found.append((window, windowIndex, tab, panes, view)) }
                }
            }
        }
        return found
    }

    /// The pane an id names, or the focused pane of the frontmost window.
    private func locate(_ id: String?) -> (TerminalWindow, PaneContainerView, TerminalView)? {
        if let id {
            return everyPane.first { $0.view.controlID == id }.map { ($0.window, $0.panes, $0.view) }
        }
        guard let window = activeWindow else { return nil }
        return (window, window.panes, window.view)
    }

    private func paneInfo() -> [PaneInfo] {
        everyPane.map { entry in
            let view = entry.view
            let active = entry.window.host.arrangement.active == entry.tab
            let listing = view.listing
            let place = view.checkoutListing
            return PaneInfo(
                id: view.controlID ?? "?",
                window: entry.windowIndex + 1,
                tab: entry.tab + 1,
                title: listing.title,
                directory: view.currentDirectory,
                program: listing.program,
                focused: entry.panes.focusedView === view,
                visible: active && entry.window.window.isVisible,
                mood: view.attention.mood.rawValue,
                companion: view.isCompanion ? true : nil,
                checkout: place?.root,
                worktree: place?.worktree,
                branch: place?.branch,
                contested: place.flatMap { $0.contested.isEmpty ? nil : $0.contested }
            )
        }
    }
}
