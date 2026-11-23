import AppKit
import TTYAttention
import TTYIntegrations
import TTYTheme

/// The CI section: the branch's latest pipelines as bars of jobs, the open
/// pull or merge request, and why there is nothing to show when there is
/// not.
///
/// Its source polls only while the section is open, except that a commit
/// or a push is always asked about once, and a build still running is
/// checked now and then with the panel closed, so the directory bar's mark
/// and a failure notice still arrive.
@MainActor
final class CIView: NSView, PanelBody {
    var view: NSView { self }
    let title = "CI"
    var onChange: (() -> Void)?

    /// Types a command into a new split at a directory: a failed job's log
    /// through the forge's own CLI, a rerun.
    var onRunCommand: ((_ command: String, _ directory: String) -> Void)?
    /// Posts a notice: a build failed or needs approval while away.
    var onAnnounce: ((_ id: String, _ title: String, _ subtitle: String) -> Void)?
    /// The agent that was working in a repository when its branch was
    /// pushed, to colour the run it started.
    var agentForPush: ((_ root: String) -> (colour: NSColor, name: String)?)?
    /// The time drawing uses; fixed by a capture.
    var now: () -> Date = Date.init

    /// The `ci` setting. Off, nothing is read or asked.
    var isEnabled = true {
        didSet { if !isEnabled, oldValue { reset(nil) } }
    }

    private(set) var repository: GitRepository?
    private(set) var status: CIStatus?
    private let source: CISource
    private var poller: Poller?
    private var lastRead = Date.distantPast
    private var recency = Recency<String, CIState>()
    private var pushedBy: (sha: String, colour: NSColor, name: String)?
    private var theme: ResolvedTheme?
    private var segments: [(rect: CGRect, job: CIJob, pipeline: CIPipeline)] = []
    private var names: [(rect: CGRect, pipeline: CIPipeline)] = []
    private var reviewRect: CGRect?
    private var tracking: NSTrackingArea?
    private var stripeTimer: Timer?
    private var stripePhase: CGFloat = 0

    init(source: CISource = CISource()) {
        self.source = source
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    // MARK: - PanelBody

    var badge: String? {
        guard let systems = repository?.systems, !systems.isEmpty else { return nil }
        return systems.prefix(2).map(\.name).joined(separator: " + ")
    }

    var hasContent: Bool { repository.flatMap(CIForge.resolve) != nil }

    var isActive = false
    var isExpanded = false {
        didSet {
            guard isExpanded != oldValue else { return }
            let poller = poller
            let visible = isExpanded
            Task { await poller?.setVisible(visible) }
            updateStripes()
        }
    }

    var mark: SectionMark {
        guard let status else { return .none }
        if status.problem != nil, status.pipelines.isEmpty { return .none }
        return SectionMark(state: Self.mood(status.state))
    }

    /// The state of the build as the shared vocabulary has it.
    static func mood(_ state: CIState?) -> PaneAttention.Mood {
        switch state {
        case .running?, .queued?: .working
        case .waiting?: .waiting
        case .failed?: .failed
        case .passed?: .done
        default: .idle
        }
    }

    /// The directory bar's mark for a directory, when it is in the
    /// repository this section watches.
    func mood(forDirectory directory: String) -> PaneAttention.Mood? {
        // The pane may say /private/tmp where the repository was found
        // as /tmp; compare the two spelled the same way.
        guard let root = repository.map({ ($0.root as NSString).standardizingPath }) else { return nil }
        let place = (directory as NSString).standardizingPath
        guard place == root || place.hasPrefix(root + "/") else { return nil }
        return Self.mood(status?.state)
    }

    func apply(_ theme: ResolvedTheme) {
        self.theme = theme
        needsDisplay = true
    }

    /// Re-reads the repository on the beat -- a few small files in `.git`
    /// -- and asks CI again when the commit changes or the branch is pushed.
    func follow(directory: String?, repository root: String?) {
        guard isEnabled, let root else {
            if repository != nil { reset(nil) }
            return
        }
        if root == repository?.root, now().timeIntervalSince(lastRead) < 2 { return }
        lastRead = now()
        let read = GitRepository.read(root: root)
        guard let read, CIForge.resolve(read) != nil else {
            if repository != nil || read != nil { reset(read) }
            return
        }
        guard let previous = repository, previous.root == read.root else {
            reset(read)
            return
        }
        repository = read
        if read.head != previous.head {
            status = nil
            recency = Recency()
            changed()
            Task { await poller?.poke() }
        } else if read.pushed != previous.pushed, read.pushed != nil {
            // A push: a run is about to start. Note who was working.
            if let sha = read.pushed, let agent = agentForPush?(read.root) {
                pushedBy = (sha, agent.colour, agent.name)
            }
            let source = source
            let poller = poller
            Task {
                await source.notePush()
                await poller?.poke()
            }
        }
    }

    private func reset(_ repository: GitRepository?) {
        let old = poller
        Task { await old?.stop() }
        self.repository = repository
        status = nil
        recency = Recency()
        pushedBy = nil
        poller = nil
        if let repository, CIForge.resolve(repository) != nil {
            let poller = Poller(schedule: .ci) { [weak self] in
                guard let self else { return Poller.Outcome(busy: false) }
                return await self.poll()
            }
            self.poller = poller
            let visible = isExpanded
            Task {
                await poller.setVisible(visible)
                // Asked once even while closed: the directory bar's mark.
                if !visible { await poller.poke() }
            }
        }
        changed()
    }

    private func poll() async -> Poller.Outcome {
        guard let repository else { return Poller.Outcome(busy: false) }
        let (status, outcome) = await source.fetch(repository)
        // The repository moved on while the request was out.
        guard repository.root == self.repository?.root, repository.head == self.repository?.head else {
            return Poller.Outcome(busy: false)
        }
        receive(status)
        return outcome
    }

    private func receive(_ status: CIStatus?) {
        let before = self.status?.state
        self.status = status
        var states: [String: CIState] = [:]
        for pipeline in status?.pipelines ?? [] {
            for job in pipeline.jobs { states[job.id] = job.state }
        }
        recency.update(states, at: now())
        if let before, before.isActive, let after = status?.state, after == .failed || after == .waiting {
            announce(after)
        }
        changed()
    }

    /// A build that failed, or stopped for approval, while nobody was
    /// looking. Not for success: a notice per green build would bury the
    /// ones that matter.
    private func announce(_ state: CIState) {
        let looking = NSApp.isActive && window?.isKeyWindow == true
        guard !looking, let status, let repository else { return }
        let name = (repository.root as NSString).lastPathComponent
        let branch = repository.branch ?? String(status.commit.prefix(7))
        let failed = status.pipelines.filter { $0.state == state }.map(\.name)
        onAnnounce?(
            "ci-\(status.commit)-\(state.rawValue)",
            state == .failed ? "Build failed on \(branch)" : "Build waiting for approval on \(branch)",
            Untrusted.text("\(name): \(failed.joined(separator: ", "))", limit: 200))
    }

    private func changed() {
        needsDisplay = true
        updateStripes()
        onChange?()
    }

    // MARK: - Layout

    private let pad: CGFloat = 14
    private let pipelineHeight: CGFloat = 46

    var preferredHeight: CGFloat {
        guard let status else { return 40 }
        var height: CGFloat = 8 + 20
        if status.problem != nil { height += 20 }
        height += status.pipelines.isEmpty ? 22 : CGFloat(status.pipelines.count) * pipelineHeight
        if status.review != nil { height += 34 }
        return height + 6
    }

    // MARK: - Drawing

    private var palette: ChangesView.Palette { ChangesView.Palette(theme ?? .defaults) }

    private func colour(_ state: CIState, _ p: ChangesView.Palette) -> NSColor {
        switch state {
        case .passed: p.added
        case .failed: p.removed
        case .running: p.accent
        case .waiting: p.mixed
        case .queued: p.ink(0.16)
        case .cancelled, .skipped: p.ink(0.28)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let p = palette
        (p.paper.blended(withFraction: 0.035, of: p.ink) ?? p.paper).setFill()
        bounds.fill()
        segments = []
        names = []
        reviewRect = nil
        guard let status else {
            line("Asking…", at: 8, p.ink(0.4))
            return
        }
        let date = now()
        var y: CGFloat = 6

        // Which commit, and who pushed it.
        let meta = NSMutableAttributedString(
            string: String(status.commit.prefix(7)),
            attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium), .foregroundColor: p.ink(0.75),
            ])
        if let pushedBy, pushedBy.sha == status.commit {
            meta.append(
                NSAttributedString(
                    string: "  pushed by ",
                    attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: p.ink(0.45)]))
            meta.append(
                NSAttributedString(
                    string: "■ " + Untrusted.text(pushedBy.name, limit: 40),
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: pushedBy.colour,
                    ]))
        }
        meta.draw(at: CGPoint(x: pad, y: y))
        y += 20

        if let problem = status.problem {
            line(Self.describe(problem), at: y, p.ink(0.5))
            y += 20
        }
        let faded = status.problem != nil
        if status.pipelines.isEmpty, status.problem == nil {
            line("No runs for this commit yet", at: y, p.ink(0.4))
            y += 22
        }
        for pipeline in status.pipelines {
            drawPipeline(pipeline, at: y, faded: faded, date: date, p)
            y += pipelineHeight
        }
        if let review = status.review {
            let rect = CGRect(x: pad, y: y + 4, width: bounds.width - pad * 2, height: 26)
            reviewRect = rect
            p.ink(0.06).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
            let label =
                (status.forge.isGitLab ? "MR !" : "PR #") + "\(review.number) · "
                + Untrusted.text(review.title, limit: 120)
            let text = NSAttributedString(
                string: label, attributes: [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: p.ink(0.8)])
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            let shown = NSMutableAttributedString(attributedString: text)
            shown.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: shown.length))
            shown.draw(
                with: rect.insetBy(dx: 9, dy: 5).offsetBy(dx: 0, dy: 1).insetBy(dx: 0, dy: 0),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            if review.draft {
                p.ink(0.35).setFill()
                NSBezierPath(ovalIn: CGRect(x: rect.maxX - 16, y: rect.midY - 4, width: 8, height: 8)).fill()
            }
        }
    }

    private func drawPipeline(_ pipeline: CIPipeline, at y: CGFloat, faded: Bool, date: Date, _ p: ChangesView.Palette)
    {
        let alpha: CGFloat = faded ? 0.45 : 1
        let name = NSAttributedString(
            string: Untrusted.text(pipeline.name, limit: 60),
            attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: p.ink(0.85 * alpha)])
        let done = pipeline.jobs.filter { !$0.state.isActive }.count
        let summary =
            pipeline.state.isActive && !pipeline.jobs.isEmpty
            ? "\(done) of \(pipeline.jobs.count)" : pipeline.state.rawValue
        let right = NSAttributedString(
            string: summary,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium),
                .foregroundColor: pipeline.state.isActive
                    ? p.ink(0.5) : colour(pipeline.state, p).withAlphaComponent(alpha),
            ])
        let rightWidth = ceil(right.size().width)
        right.draw(at: CGPoint(x: bounds.width - pad - rightWidth, y: y + 1))
        // The name stops short of the state, cut at its end.
        let nameWidth = max(0, min(ceil(name.size().width), bounds.width - pad * 2 - rightWidth - 10))
        name.draw(
            with: CGRect(x: pad, y: y, width: nameWidth, height: 16),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        names.append((CGRect(x: pad, y: y, width: nameWidth, height: 16), pipeline))

        let bar = CGRect(x: pad, y: y + 19, width: bounds.width - pad * 2, height: 10)
        let jobs =
            pipeline.jobs.isEmpty ? [CIJob(id: pipeline.id, name: pipeline.name, state: pipeline.state)] : pipeline.jobs
        // A job's share of the bar is its time, so a slow job looks slow;
        // one not started yet gets a token share to be seen at all.
        let weights = jobs.map { max(20, $0.duration(at: date) ?? 30) }
        let total = weights.reduce(0, +)
        let gap: CGFloat = 2
        var x = bar.minX
        let usable = bar.width - gap * CGFloat(jobs.count - 1)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bar, xRadius: 3, yRadius: 3).addClip()
        for (job, weight) in zip(jobs, weights) {
            let width = max(3, usable * CGFloat(weight / total))
            let rect = CGRect(x: x, y: bar.minY, width: width, height: bar.height)
            colour(job.state, p).withAlphaComponent(alpha).setFill()
            rect.fill()
            if job.state == .running { drawStripes(in: rect, p) }
            let glow = CGFloat(recency.glow(of: job.id, at: date))
            if glow > 0 {
                p.ink.withAlphaComponent(0.5 * glow).setFill()
                CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 2).fill()
            }
            segments.append((rect, job, pipeline))
            x += width + gap
        }
        NSGraphicsContext.restoreGraphicsState()

        // Names under the bar where each segment has room for one.
        for (rect, job, _) in segments.suffix(jobs.count) where rect.width >= 34 {
            let label = NSAttributedString(
                string: Untrusted.text(job.name, limit: 40),
                attributes: [
                    .font: NSFont.systemFont(ofSize: 9.5),
                    .foregroundColor: job.state == .running ? p.accent : p.ink(0.45 * alpha),
                ])
            label.draw(
                with: CGRect(x: rect.minX, y: bar.maxY + 2, width: rect.width - 2, height: 12),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    /// Diagonal stripes marching across a running job, the panel's one
    /// motion while a build runs.
    private func drawStripes(in rect: CGRect, _ p: ChangesView.Palette) {
        NSGraphicsContext.saveGraphicsState()
        rect.clip()
        p.paper.withAlphaComponent(0.22).setFill()
        var x = rect.minX - rect.height + stripePhase.truncatingRemainder(dividingBy: 8) - 8
        while x < rect.maxX {
            let stripe = NSBezierPath()
            stripe.move(to: CGPoint(x: x, y: rect.maxY))
            stripe.line(to: CGPoint(x: x + 4, y: rect.maxY))
            stripe.line(to: CGPoint(x: x + 4 + rect.height, y: rect.minY))
            stripe.line(to: CGPoint(x: x + rect.height, y: rect.minY))
            stripe.close()
            stripe.fill()
            x += 8
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func line(_ text: String, at y: CGFloat, _ colour: NSColor) {
        NSAttributedString(
            string: text, attributes: [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: colour]
        )
        .draw(
            with: CGRect(x: pad, y: y, width: bounds.width - pad * 2, height: 16),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    static func describe(_ problem: SourceProblem) -> String {
        switch problem {
        case .unauthenticated(let hint): "Sign in with `\(hint)` to see this repository's builds"
        case .notFound: "This repository's builds can't be found"
        case .rateLimited(let until):
            "Rate limited until \(until.formatted(date: .omitted, time: .shortened))"
        case .unreachable: "Can't reach the server; trying again"
        case .malformed: "The server's answer wasn't understood"
        }
    }

    /// Ticks the running stripes at a few frames a second, and only while a
    /// job runs in an open section on screen.
    private func updateStripes() {
        let running =
            isExpanded && window != nil && !isHiddenOrHasHiddenAncestor
            && (status?.pipelines.contains { $0.jobs.contains { $0.state == .running } } ?? false)
        if running, stripeTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 10, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.stripePhase += 1
                    self.needsDisplay = true
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            stripeTimer = timer
        } else if !running, let timer = stripeTimer {
            timer.invalidate()
            stripeTimer = nil
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateStripes()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateStripes()
    }

    override func viewDidHide() {
        super.viewDidHide()
        updateStripes()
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
        if let hit = segments.first(where: { $0.rect.insetBy(dx: 0, dy: -4).contains(point) }) {
            toolTip = describe(hit.job)
            NSCursor.pointingHand.set()
        } else if names.contains(where: { $0.rect.contains(point) }) || reviewRect?.contains(point) == true {
            toolTip = nil
            NSCursor.pointingHand.set()
        } else {
            toolTip = nil
            NSCursor.arrow.set()
        }
    }

    private func describe(_ job: CIJob) -> String {
        var parts = [Untrusted.text(job.name, limit: 80), job.state.rawValue]
        if let step = job.step { parts.append("on " + Untrusted.text(step, limit: 80)) }
        if let duration = job.duration(at: now()) {
            parts.append(
                Duration.seconds(Int(duration)).formatted(.units(allowed: [.minutes, .seconds], width: .narrow)))
        }
        if job.state == .failed { parts.append("click for its log") }
        return parts.joined(separator: " · ")
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let hit = segments.first(where: { $0.rect.insetBy(dx: 0, dy: -4).contains(point) }) {
            if hit.job.state == .failed, showLog(of: hit.job, in: hit.pipeline) { return }
            open(hit.job.url ?? hit.pipeline.url)
        } else if let hit = names.first(where: { $0.rect.contains(point) }) {
            open(hit.pipeline.url)
        } else if reviewRect?.contains(point) == true {
            open(status?.review?.url)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let pipeline =
            segments.first(where: { $0.rect.insetBy(dx: 0, dy: -4).contains(point) })?.pipeline
            ?? names.first(where: { $0.rect.contains(point) })?.pipeline
        guard let pipeline else { return nil }
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem("Open in Browser") { [weak self] in self?.open(pipeline.url) })
        if pipeline.state == .failed {
            if let job = pipeline.jobs.first(where: { $0.state == .failed }) {
                menu.addItem(
                    ClosureMenuItem("Show Failed Log") { [weak self] in _ = self?.showLog(of: job, in: pipeline) })
            }
            menu.addItem(ClosureMenuItem("Rerun Failed Jobs…") { [weak self] in self?.rerun(pipeline) })
        }
        return menu
    }

    private func open(_ url: URL?) {
        guard let url else { return }
        if case .open = Links.opening(url) { NSWorkspace.shared.open(url) }
    }

    /// The forge's own CLI prints the log in a split, so it is plain what
    /// ran and the pager is the user's. Ids from the API are untrusted:
    /// only digits are typed.
    private func showLog(of job: CIJob, in pipeline: CIPipeline) -> Bool {
        guard let repository, let status, let onRunCommand else { return false }
        switch status.forge {
        case .github:
            guard let run = pipeline.runID, Self.isNumber(run), CommandLineTool.locate("gh") != nil else {
                return false
            }
            onRunCommand("gh run view \(run) --log-failed", repository.root)
        case .gitlab:
            guard Self.isNumber(job.id), CommandLineTool.locate("glab") != nil else { return false }
            onRunCommand("glab ci trace \(job.id)", repository.root)
        }
        return true
    }

    /// Reruns cost someone's CI minutes, so they are confirmed, and go
    /// through the CLI so its own permissions apply.
    private func rerun(_ pipeline: CIPipeline) {
        guard let repository, let status, let onRunCommand else { return }
        let command: String
        switch status.forge {
        case .github:
            guard let run = pipeline.runID, Self.isNumber(run) else { return }
            command = "gh run rerun \(run) --failed"
        case .gitlab:
            let failed = pipeline.jobs.filter { $0.state == .failed && Self.isNumber($0.id) }.map(\.id)
            guard !failed.isEmpty else { return }
            command = failed.map { "glab ci retry \($0)" }.joined(separator: " && ")
        }
        let alert = NSAlert()
        alert.messageText = "Rerun the failed jobs of \(Untrusted.text(pipeline.name, limit: 60))?"
        alert.informativeText = "This runs `\(command)` in a new split."
        alert.addButton(withTitle: "Rerun")
        alert.addButton(withTitle: "Cancel")
        guard let window else { return }
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            MainActor.assumeIsolated { onRunCommand(command, repository.root) }
        }
    }

    private static func isNumber(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy(\.isNumber) && text.allSatisfy(\.isASCII)
    }
}

extension CIStatus.Forge {
    var isGitLab: Bool {
        if case .gitlab = self { return true }
        return false
    }
}

/// A menu item that runs a closure; it holds the closure itself.
final class ClosureMenuItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { run() }
}
