import AppKit
import TTYAttention
import TTYSchedule
import TTYTheme

/// The Scheduled section: each job an alarm clock whose hand counts down to
/// its next run, and each run a small terminal whose screen says how it
/// went. A run is a tab of its own; clicking its terminal brings the tab
/// forward, or picks a finished run up again where it ran.
///
/// Drawn only when something changes -- a job file, a run's state, the
/// minute -- and never animated at rest: the hand moves once a minute, on a
/// timer that exists only while the section is open.
@MainActor
final class JobsView: NSView, PanelBody {
    var view: NSView { self }
    let title = "Scheduled"
    var onChange: (() -> Void)?
    /// Opens the New job sheet, or the sheet for a job to edit.
    var onEdit: ((Job?) -> Void)?
    var now: () -> Date = Date.init

    /// The app's scheduler; nil in a window that has none, as in a test.
    var scheduler: JobScheduler? {
        didSet {
            observer.map(NotificationCenter.default.removeObserver)
            observer = nil
            if let scheduler {
                observer = NotificationCenter.default.addObserver(
                    forName: JobScheduler.didChange, object: scheduler, queue: .main
                ) { [weak self] _ in MainActor.assumeIsolated { self?.changed() } }
            }
            changed()
        }
    }

    var isActive = false
    var isExpanded = false {
        didSet {
            guard isExpanded != oldValue else { return }
            isExpanded ? startMinuteTimer() : stopMinuteTimer()
            needsDisplay = true
        }
    }

    private var observer: NSObjectProtocol?
    private var minuteTimer: Timer?
    private var theme: ResolvedTheme?
    /// The theme's own drawings, for the parts it redraws.
    private var icons: ThemeIcons?
    private var selected: String?
    private var targets: [(rect: CGRect, action: Action)] = []
    private var tracking: NSTrackingArea?

    private enum Action {
        case select(String)
        case run(job: String, run: JobRun)
        case next(job: String)
        case runNow(String)
        case pause(String, Bool)
        case edit(String)
        case review(String)
        case problem(String)
        case ledgerProblem
    }

    override var isFlipped: Bool { true }

    private var jobs: [Job] { scheduler?.jobs ?? [] }
    private var problems: [(String, String)] { (scheduler?.problems ?? [:]).sorted { $0.key < $1.key } }
    private var ledgerProblem: String? { scheduler?.ledgerProblem }

    // MARK: - PanelBody

    var badge: String? { jobs.isEmpty ? nil : "\(jobs.count)" }

    var hasContent: Bool { !jobs.isEmpty || !problems.isEmpty || ledgerProblem != nil }

    var mark: SectionMark {
        let latest = jobs.compactMap { scheduler?.ledger[$0.name].runs.first }
        let state = PaneAttention.Mood.mostPressing(latest.map(Self.mood))
        if !problems.isEmpty { return SectionMark(state: .failed, label: "file error") }
        if jobs.contains(where: { scheduler?.needsApproval($0.name) == true }) {
            return SectionMark(state: .waiting, label: "needs approval")
        }
        let label = scheduler?.nextWake.map { "in " + Self.duration(from: now(), to: $0, short: true) }
        return SectionMark(state: state, label: label)
    }

    func apply(_ theme: ResolvedTheme) {
        self.theme = theme
        icons = ThemeIcons(theme.icons)
        needsDisplay = true
    }

    func follow(directory: String?, repository: String?) {}

    private func changed() {
        if let selected, !jobs.contains(where: { $0.name == selected }) { self.selected = nil }
        if selected == nil, jobs.count == 1 { selected = jobs.first?.name }
        needsDisplay = true
        onChange?()
    }

    /// Selects a job, showing its runs and actions, as a click on its row
    /// does.
    func select(_ name: String) {
        guard jobs.contains(where: { $0.name == name }) else { return }
        selected = name
        needsDisplay = true
        onChange?()
    }

    private func startMinuteTimer() {
        stopMinuteTimer()
        // On the minute, so every clock's hand and countdown move together.
        let date = now()
        let next = Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded(.down) * 60 + 60)
        let timer = Timer(fire: next, interval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.needsDisplay = true
                self?.onChange?()
            }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        minuteTimer = timer
    }

    private func stopMinuteTimer() {
        minuteTimer?.invalidate()
        minuteTimer = nil
    }

    // MARK: - Layout

    private let pad: CGFloat = 12
    private let rowHeight: CGFloat = 50
    private let stripHeight: CGFloat = 54
    private let actionsHeight: CGFloat = 26

    var preferredHeight: CGFloat {
        var height: CGFloat =
            6 + CGFloat(jobs.count) * rowHeight + CGFloat(problems.count + (ledgerProblem == nil ? 0 : 1)) * 22
        if selected != nil { height += stripHeight + actionsHeight }
        return height + 6
    }

    private var palette: ChangesView.Palette { ChangesView.Palette(theme ?? .defaults) }

    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }

    override func draw(_ dirtyRect: NSRect) {
        let p = palette
        (p.paper.blended(withFraction: 0.035, of: p.ink) ?? p.paper).setFill()
        bounds.fill()
        targets = []
        var y: CGFloat = 6
        let date = now()
        for (index, job) in jobs.enumerated() {
            drawRow(job, colour: p.agent(index), at: y, date: date, p)
            y += rowHeight
            if job.name == selected {
                drawRuns(of: job, at: y, date: date, p)
                y += stripHeight
                drawActions(for: job, at: y, p)
                y += actionsHeight
            }
        }
        // A file's name and its parse failure quote what is in the folder,
        // which anything could have written.
        var lines = problems.map { (Untrusted.text("\($0.0).md: \($0.1)", limit: 300), Action.problem($0.0)) }
        if let ledgerProblem { lines.append((Untrusted.text(ledgerProblem, limit: 300), .ledgerProblem)) }
        for (line, action) in lines {
            let rect = CGRect(x: pad, y: y, width: bounds.width - pad * 2, height: 20)
            targets.append((rect, action))
            p.removed.setFill()
            CGRect(x: rect.minX, y: rect.midY - 3, width: 6, height: 6).fill()
            text(line, at: CGPoint(x: rect.minX + 12, y: rect.minY + 3), size: 11, colour: p.ink(0.75))
            y += 22
        }
    }

    /// One job: its clock, its name in its colour, what runs it, when, and
    /// its last few runs as squares.
    private func drawRow(_ job: Job, colour: NSColor, at y: CGFloat, date: Date, _ p: ChangesView.Palette) {
        let rect = CGRect(x: 4, y: y, width: bounds.width - 8, height: rowHeight - 4)
        targets.append((rect, .select(job.name)))
        if job.name == selected {
            p.ink(0.06).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
        }
        let runs = scheduler?.runs(of: job.name) ?? []
        let latest = runs.first
        let working = latest?.isLive == true
        let pixel = PixelArt.pixel(2, scale: scale)
        let progress = JobPlanner.progress(of: job, now: date)
        let themed = icons?.rows(.clock, fraction: progress)
        let art = themed ?? PixelArt.clock(progress: progress)
        // The column the names start in is the built-in clock's, so a
        // sheet's clock does not move them.
        let size = PixelArt.size(of: PixelArt.clock(progress: 0), pixel: pixel)
        let drawn = PixelArt.size(of: art, pixel: pixel)
        let origin = CGPoint(
            x: pad + ((size.width - drawn.width) / 2 / pixel).rounded() * pixel,
            y: (rect.midY - drawn.height / 2).rounded())
        let faint = job.paused
        let hand = faint ? p.ink(0.25) : working ? p.accent : p.ink(0.9)
        var colours: [Character: NSColor] = [
            "a": p.ink(faint ? 0.15 : 0.32), "b": p.ink(faint ? 0.15 : 0.5),
            "c": p.paper.blended(withFraction: 0.08, of: p.ink) ?? p.paper, "d": p.ink(faint ? 0.15 : 0.4),
            "h": hand,
        ]
        if let icons, themed != nil {
            colours = icons.colours(.clock, roles: ["h": hand])
            // A paused job's clock is faded, whoever drew it.
            if faint { colours = colours.mapValues { $0 == hand ? $0 : $0.withAlphaComponent(0.4) } }
        }
        PixelArt.draw(art, colours: colours, at: origin, pixel: pixel)

        var x = pad + size.width + 10
        let top = rect.minY + 5
        colour.withAlphaComponent(faint ? 0.4 : 1).setFill()
        CGRect(x: x, y: top + 4, width: 7, height: 7).fill()
        let right = rect.maxX - 8
        let status = statusText(job, latest: latest, date: date, p)
        let statusWidth = textWidth(status.0, size: 10.5, mono: true)
        x += 12
        text(
            job.name, at: CGPoint(x: x, y: top), size: 12, colour: p.ink(faint ? 0.5 : 0.92), weight: .semibold,
            maxWidth: right - statusWidth - 8 - x)
        text(
            job.agent.rawValue + " · " + Untrusted.text(job.model ?? "default", limit: 60),
            at: CGPoint(x: x, y: top + 15), size: 10.5, colour: p.ink(0.6), mono: true)
        text(job.cadence, at: CGPoint(x: x, y: top + 28), size: 10.5, colour: p.ink(0.5))
        text(status.0, at: CGPoint(x: right - statusWidth, y: top + 1), size: 10.5, colour: status.1, mono: true)
        // The last runs, newest first as in the strip below, in the squares
        // the state vocabulary uses.
        let recent = runs.prefix(6)
        var square = right - CGFloat(recent.count) * 9 + 3
        for run in recent {
            drawSquare(
                Self.mood(run), missed: run.outcome == .missed || run.outcome == .skipped,
                in: CGRect(x: square, y: top + 20, width: 6, height: 6), p)
            square += 9
        }
    }

    private func statusText(_ job: Job, latest: JobRun?, date: Date, _ p: ChangesView.Palette) -> (String, NSColor) {
        if scheduler?.needsApproval(job.name) == true { return ("needs approval", p.mixed) }
        if let latest, latest.isLive {
            return latest.outcome == .waiting ? ("waiting", p.mixed) : ("running", p.accent)
        }
        if job.paused { return ("paused", p.ink(0.45)) }
        guard let next = job.next(after: date) else { return (job.repeats ? "never" : "passed", p.ink(0.45)) }
        return ("in " + Self.duration(from: date, to: next, short: false), p.ink(0.65))
    }

    /// The selected job's runs as small terminals, the next one first.
    private func drawRuns(of job: Job, at y: CGFloat, date: Date, _ p: ChangesView.Palette) {
        let pixel = PixelArt.pixel(2, scale: scale)
        let size = PixelArt.size(of: icons?.rows(.runNext) ?? PixelArt.monitor(.next), pixel: pixel)
        let cell = size.width + 12
        var x = pad + 4
        let fits = max(1, Int((bounds.width - pad * 2) / cell))
        var shown: [(glyph: PixelArt.MonitorGlyph, label: String, action: Action?)] = []
        if !job.paused, let next = job.next(after: date) {
            shown.append((.next, Self.when(next, now: date), .next(job: job.name)))
        }
        for run in (scheduler?.runs(of: job.name) ?? []).prefix(fits - shown.count) {
            shown.append((Self.glyph(run), Self.when(run.scheduled, now: date), .run(job: job.name, run: run)))
        }
        for item in shown {
            let origin = CGPoint(x: x, y: y + 6)
            drawRun(item.glyph, at: origin, pixel: pixel, p)
            let label = item.label
            let width = textWidth(label, size: 9.5, mono: true)
            text(
                label, at: CGPoint(x: origin.x + size.width / 2 - width / 2, y: origin.y + size.height + 4), size: 9.5,
                colour: p.ink(item.glyph == .next ? 0.45 : 0.7), mono: true)
            if let action = item.action {
                targets.append((CGRect(x: x - 4, y: y + 2, width: cell - 4, height: stripHeight - 4), action))
            }
            x += cell
        }
    }

    private func drawActions(for job: Job, at y: CGFloat, _ p: ChangesView.Palette) {
        var x = pad + 4
        let links: [(String, Action)] =
            scheduler?.needsApproval(job.name) == true
            ? [("Review…", .review(job.name)), ("Edit…", .edit(job.name))]
            : [
                ("Run now", .runNow(job.name)), (job.paused ? "Resume" : "Pause", .pause(job.name, !job.paused)),
                ("Edit…", .edit(job.name)),
            ]
        for (label, action) in links {
            let width = text(label, at: CGPoint(x: x, y: y + 4), size: 11, colour: p.accent)
            targets.append((CGRect(x: x - 3, y: y, width: width + 6, height: 20), action))
            x += width + 14
        }
    }

    private func drawSquare(_ mood: PaneAttention.Mood, missed: Bool, in rect: CGRect, _ p: ChangesView.Palette) {
        if missed {
            p.ink(0.45).setStroke()
            let path = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
            path.lineWidth = 1
            path.stroke()
            return
        }
        stateColour(mood, p).setFill()
        rect.fill()
    }

    private func stateColour(_ mood: PaneAttention.Mood, _ p: ChangesView.Palette) -> NSColor {
        switch mood {
        case .working: p.accent
        case .waiting: p.mixed
        case .done: p.added
        case .failed: p.removed
        case .idle: p.ink(0.35)
        }
    }

    /// A run's screen: the theme's when its sheet draws that state, else
    /// the built-in.
    private func drawRun(_ glyph: PixelArt.MonitorGlyph, at origin: CGPoint, pixel: CGFloat, _ p: ChangesView.Palette) {
        let colours = monitorColours(glyph, p)
        let part: IconPart =
            switch glyph {
            case .next: .runNext
            case .working: .runWorking
            case .waiting: .runWaiting
            case .done: .runDone
            case .failed: .runFailed
            case .missed: .runMissed
            case .stopped: .runStopped
            }
        if let icons, let rows = icons.rows(part) {
            PixelArt.draw(rows, colours: icons.colours(part, roles: colours), at: origin, pixel: pixel)
        } else {
            PixelArt.draw(PixelArt.monitor(glyph), colours: colours, at: origin, pixel: pixel)
        }
    }

    private func monitorColours(_ glyph: PixelArt.MonitorGlyph, _ p: ChangesView.Palette) -> [Character: NSColor] {
        let lit: NSColor =
            switch glyph {
            case .working: p.accent
            case .waiting: p.mixed
            case .done: p.added
            case .failed: p.removed
            case .missed, .stopped: p.ink(0.45)
            case .next: p.ink(0.2)
            }
        let quiet = glyph == .next || glyph == .missed
        return [
            "a": p.ink(quiet ? 0.18 : 0.3), "b": p.ink(0.12),
            // A dim screen the glyph lights up, so the glyph carries the state.
            "s": glyph == .next ? p.paper : (p.paper.blended(withFraction: 0.16, of: lit) ?? p.paper), "g": lit,
        ]
    }

    // MARK: - Words

    static func mood(_ run: JobRun) -> PaneAttention.Mood {
        switch run.outcome {
        case .working: .working
        case .waiting: .waiting
        case .done: .done
        case .failed: .failed
        // Waiting on the user to approve its file.
        case .unapproved: .waiting
        case .stopped, .missed, .skipped: .idle
        }
    }

    static func glyph(_ run: JobRun) -> PixelArt.MonitorGlyph {
        switch run.outcome {
        case .working: .working
        case .waiting: .waiting
        case .done: .done
        case .failed: .failed
        case .stopped: .stopped
        case .unapproved: .waiting
        case .missed, .skipped: .missed
        }
    }

    /// "3h 18m", or "3h" short; days past a day.
    static func duration(from start: Date, to end: Date, short: Bool) -> String {
        let minutes = max(0, Int((end.timeIntervalSince(start) / 60).rounded(.up)))
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return short || minutes % 60 == 0 ? "\(hours)h" : "\(hours)h \(minutes % 60)m" }
        let days = hours / 24
        return short || hours % 24 == 0 ? "\(days)d" : "\(days)d \(hours % 24)h"
    }

    /// A run's time: the clock today, the weekday this week, else the date.
    static func when(_ date: Date, now: Date) -> String {
        let calendar = Calendar.autoupdatingCurrent
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        if calendar.isDate(date, inSameDayAs: now) {
            formatter.dateFormat = "HH:mm"
        } else if abs(date.timeIntervalSince(now)) < 6 * 86400 {
            formatter.dateFormat = "EEE"
        } else {
            formatter.dateFormat = "MMM d"
        }
        return formatter.string(from: date)
    }

    private func describe(_ run: JobRun, now date: Date) -> String {
        var parts = [Self.when(run.scheduled, now: date)]
        switch run.outcome {
        case .working: parts.append("working")
        case .waiting: parts.append("waiting for you")
        case .done: parts.append("done")
        case .failed: parts.append("failed")
        case .stopped: parts.append("closed before it finished")
        case .missed: parts.append("missed: Scry was closed or the Mac asleep")
        case .skipped: parts.append("skipped: the last run was still going")
        case .unapproved: parts.append("not run: its file was not approved")
        }
        switch run.problem {
        case .signedOut: parts.append("the agent is not signed in")
        case .couldNotStart: parts.append("could not start: is the folder still there?")
        case .noWorktree: parts.append("could not make its worktree: is the folder in a repository with a commit?")
        case .agentDidNotStart: parts.append("the agent did not start")
        case nil: break
        }
        if let tree = run.worktree, tree.state == .kept {
            parts.append("its worktree has changes, kept at " + Untrusted.text(tree.path, limit: 200))
        }
        if run.caughtUp { parts.append("caught up late") }
        if let started = run.started, let ended = run.ended {
            parts.append("took " + Self.duration(from: started, to: ended, short: false))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Text

    @discardableResult
    private func text(
        _ string: String, at point: CGPoint, size: CGFloat, colour: NSColor, weight: NSFont.Weight = .regular,
        mono: Bool = false, maxWidth: CGFloat? = nil
    ) -> CGFloat {
        let font =
            mono
            ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
            : NSFont.systemFont(ofSize: size, weight: weight)
        let attributed = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: colour])
        let room = maxWidth ?? (bounds.width - point.x - pad)
        let width = min(ceil(attributed.size().width), max(0, room))
        attributed.draw(
            with: CGRect(x: point.x, y: point.y, width: width, height: ceil(attributed.size().height)),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        return width
    }

    private func textWidth(_ string: String, size: CGFloat, mono: Bool = false) -> CGFloat {
        let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: .regular) : NSFont.systemFont(ofSize: size)
        return ceil(NSAttributedString(string: string, attributes: [.font: font]).size().width)
    }

    // MARK: - Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let hit = targets.last(where: { $0.rect.contains(point) }) else {
            toolTip = nil
            return
        }
        let date = now()
        switch hit.action {
        case .select(let name):
            guard let job = jobs.first(where: { $0.name == name }) else { return }
            let next =
                job.paused
                ? "paused"
                : job.next(after: date).map { "next run " + Self.when($0, now: date) } ?? "never runs"
            toolTip = "\(job.cadence) · \(next) · in " + Untrusted.text(job.folder, limit: 200)
        case .run(_, let run):
            toolTip = describe(run, now: date)
        case .next:
            toolTip = "The next run"
        case .problem(let name):
            toolTip = "Open " + Untrusted.text(name, limit: 80) + ".md"
        case .review:
            toolTip = "See what this job would do, and approve it to run on its schedule"
        case .ledgerProblem:
            toolTip = "Show the unreadable history in the Finder"
        case .runNow, .pause, .edit:
            toolTip = nil
        }
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let hit = targets.last(where: { $0.rect.contains(point) }) else { return }
        switch hit.action {
        case .select(let name):
            selected = selected == name ? nil : name
            needsDisplay = true
            onChange?()
        case .run(let name, let run):
            if scheduler?.open(run.id) == true { return }
            showMenu(for: run, of: name, at: point)
        case .next:
            break
        case .runNow(let name):
            runNow(name)
        case .pause(let name, let paused):
            scheduler?.setPaused(paused, name)
        case .edit(let name):
            onEdit?(jobs.first { $0.name == name })
        case .review(let name):
            review(name, thenRun: false)
        case .problem(let name):
            if let url = scheduler?.folder.file(for: name) { NSWorkspace.shared.open(url) }
        case .ledgerProblem:
            if let url = scheduler?.historyFolder { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let hit = targets.last(where: { $0.rect.contains(point) }), case .select(let name) = hit.action,
            let job = jobs.first(where: { $0.name == name })
        else { return super.rightMouseDown(with: event) }
        let menu = NSMenu()
        if scheduler?.needsApproval(name) == true {
            menu.addItem(MenuAction.item("Review and Approve…") { [weak self] in self?.review(name, thenRun: false) })
        }
        menu.addItem(MenuAction.item("Run Now") { [weak self] in self?.runNow(name) })
        menu.addItem(
            MenuAction.item(job.paused ? "Resume" : "Pause") { [weak self] in
                self?.scheduler?.setPaused(!job.paused, name)
            })
        menu.addItem(MenuAction.item("Edit…") { [weak self] in self?.onEdit?(job) })
        menu.addItem(.separator())
        menu.addItem(
            MenuAction.item("Show File in Finder") { [weak self] in
                guard let url = self?.scheduler?.folder.file(for: name) else { return }
                NSWorkspace.shared.activateFileViewerSelecting([url])
            })
        menu.addItem(MenuAction.item("Move to Trash") { [weak self] in self?.scheduler?.trash(name) })
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    /// A run whose tab has closed: continue it through the agent's own
    /// resume, where the agent allows, or run the job again.
    private func showMenu(for run: JobRun, of name: String, at point: CGPoint) {
        guard let job = jobs.first(where: { $0.name == name }) else { return }
        let menu = NSMenu()
        if run.problem == .signedOut {
            menu.addItem(
                MenuAction.item("Sign In to \(job.agent.displayName)…") { [weak self] in
                    _ = self?.scheduler?.signIn(for: name)
                })
            menu.addItem(.separator())
        } else if run.started != nil, run.problem == nil, job.agent.resumeCommand(session: run.session) != nil {
            menu.addItem(
                MenuAction.item("Continue This Run") { [weak self] in _ = self?.scheduler?.resume(run.id, of: name) })
        }
        if let tree = run.worktree, tree.state == .kept {
            menu.addItem(
                MenuAction.item("Show Worktree in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: tree.path)])
                })
        }
        menu.addItem(MenuAction.item("Run Again Now") { [weak self] in self?.runNow(name) })
        menu.popUp(positioning: nil, at: point, in: self)
    }

    // MARK: - Approval

    /// Runs a job now. Running is approving, so a job whose file is not
    /// approved is shown first, for the user to see what they approve.
    private func runNow(_ name: String) {
        guard scheduler?.needsApproval(name) == true else {
            scheduler?.runNow(name)
            return
        }
        review(name, thenRun: true)
    }

    /// Shows what a job would do and asks to approve it: its file changed
    /// since it was approved, or was never approved -- written by hand, or
    /// by another program, which may be an agent in a pane.
    private func review(_ name: String, thenRun run: Bool) {
        guard let job = jobs.first(where: { $0.name == name }) else { return }
        let alert = NSAlert()
        alert.messageText = run ? "Approve and run “\(name)”?" : "Approve “\(name)”?"
        alert.informativeText = Self.review(job, approved: scheduler?.ledger[name].approval != nil)
        alert.addButton(withTitle: run ? "Approve and Run" : "Approve")
        alert.addButton(withTitle: "Cancel")
        // What the sheet shows is what is approved: a file changed while it
        // was open is not.
        let reading = scheduler?.reading(of: name)
        let decide: @MainActor (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn, let scheduler = self?.scheduler else { return }
            run ? scheduler.runNow(name, reading: reading) : scheduler.approve(name, reading: reading)
        }
        if let window {
            alert.beginSheetModal(for: window) { response in MainActor.assumeIsolated { decide(response) } }
        } else {
            decide(alert.runModal())
        }
    }

    /// What a job would do, for the user to approve: who runs, where, with
    /// what permission, when, and the start of its prompt. All of it is
    /// from a file anything could have written, so all of it is cleaned.
    static func review(_ job: Job, approved: Bool) -> String {
        let permission: String =
            switch job.permission {
            case .read: "read only"
            case .edit: "edit files without asking"
            case .run: "edit files and run commands without asking"
            }
        let prompt = job.prompt.split(whereSeparator: \.isNewline).prefix(6)
            .map { "  " + Untrusted.text(String($0), limit: 160) }
        let lines =
            [
                approved
                    ? "Its file changed since it was approved." : "Its file was written outside Scry's job sheet.",
                "",
                "Agent: " + job.agent.displayName + (job.model.map { " · " + Untrusted.text($0, limit: 60) } ?? ""),
                "Folder: " + Untrusted.text(job.folder, limit: 200)
                    + (job.isolation == .worktree ? " (a worktree for each run)" : ""),
                "It may: " + permission,
                "When: " + Untrusted.text(job.cadence, limit: 120),
                "",
                "Prompt:",
            ] + prompt
        return lines.joined(separator: "\n")
    }
}
