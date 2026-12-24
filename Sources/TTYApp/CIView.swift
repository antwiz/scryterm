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
    /// The theme's own drawings, for the parts it redraws.
    private var icons: ThemeIcons?
    private var segments: [(rect: CGRect, job: CIJob, pipeline: CIPipeline)] = []
    private var names: [(rect: CGRect, pipeline: CIPipeline)] = []
    private var reviewRect: CGRect?
    /// The clock's dots, for hovering and clicking: name, state, number,
    /// times, and the job and pipeline they belong to.
    private var stepDots:
        [(
            rect: CGRect, name: String, state: CIState, number: Int, startedAt: Date?, finishedAt: Date?, job: CIJob,
            pipeline: CIPipeline
        )] = []
    /// The job the user put on the clock, by id.
    private var pickedJob: String?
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
        icons = ThemeIcons(theme)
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
                // Gone: the poller stops rather than outlive the view.
                guard let self else { return nil }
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
        // In a window of its own, the section leaves the keyboard with the
        // terminal it follows.
        let looked = (window as? SectionPanel)?.terminal ?? window
        let looking = NSApp.isActive && looked?.isKeyWindow == true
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
    private let pipelineHeight: CGFloat = 38
    private let clockSize: CGFloat = 132

    var preferredHeight: CGFloat {
        guard let status else { return 40 }
        var height: CGFloat = 8 + 20
        if status.problem != nil { height += 20 }
        height += status.pipelines.isEmpty ? 22 : CGFloat(status.pipelines.count) * pipelineHeight
        if selected(in: status) != nil { height += 20 + clockSize + 14 }
        if status.review != nil { height += 34 }
        return height + 6
    }

    /// The job the clock shows: the one picked, else the one running, else
    /// the one that failed, else the first.
    private func selected(in status: CIStatus) -> (job: CIJob, pipeline: CIPipeline)? {
        let all = status.pipelines.flatMap { pipeline in pipeline.jobs.map { (job: $0, pipeline: pipeline) } }
        if let id = pickedJob, let found = all.first(where: { $0.job.id == id }) { return found }
        return all.first { $0.job.state == .running } ?? all.first { $0.job.state == .failed } ?? all.first
    }

    /// What the clock face shows a dot for: the job's steps where the forge
    /// reports them (GitHub), else the pipeline's jobs (GitLab).
    private struct Tick {
        var name: String
        var state: CIState
        var number: Int
        var startedAt: Date?
        var finishedAt: Date?
        var job: CIJob
    }

    private func ticks(for job: CIJob, in pipeline: CIPipeline) -> [Tick] {
        if !job.steps.isEmpty {
            return job.steps.map {
                Tick(
                    name: $0.name, state: $0.state, number: $0.number, startedAt: $0.startedAt,
                    finishedAt: $0.finishedAt, job: job)
            }
        }
        return pipeline.jobs.enumerated().map {
            Tick(
                name: $1.name, state: $1.state, number: $0 + 1, startedAt: $1.startedAt, finishedAt: $1.finishedAt,
                job: $1)
        }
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
        stepDots = []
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
        stepDots = []
        if let (job, pipeline) = selected(in: status) {
            drawClock(job, in: pipeline, at: y, date: date, p)
            y += 20 + clockSize + 6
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

    /// A pipeline: its name and where it stands, and a dot per job, in
    /// order, coloured by state. The running job's dot pulses; a click
    /// puts that job on the clock below.
    private func drawPipeline(_ pipeline: CIPipeline, at y: CGFloat, faded: Bool, date: Date, _ p: ChangesView.Palette)
    {
        let alpha: CGFloat = faded ? 0.45 : 1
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
        let name = NSAttributedString(
            string: Untrusted.text(pipeline.name, limit: 60),
            attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: p.ink(0.85 * alpha)])
        let nameWidth = max(0, min(ceil(name.size().width), bounds.width - pad * 2 - rightWidth - 10))
        name.draw(
            with: CGRect(x: pad, y: y, width: nameWidth, height: 16),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        names.append((CGRect(x: pad, y: y, width: nameWidth, height: 16), pipeline))

        let jobs =
            pipeline.jobs.isEmpty ? [CIJob(id: pipeline.id, name: pipeline.name, state: pipeline.state)] : pipeline.jobs
        let pixel = PixelArt.pixel(1, scale: window?.backingScaleFactor ?? 2)
        let size: CGFloat = 10
        let step = min(16, (bounds.width - pad * 2) / CGFloat(max(1, jobs.count)))
        let picked = status.flatMap { selected(in: $0)?.job.id }
        for (index, job) in jobs.enumerated() {
            let rect = CGRect(x: (pad + CGFloat(index) * step).rounded(), y: y + 21, width: size, height: size)
            drawDot(job.state, in: rect, glow: recency.glow(of: job.id, at: date), alpha: alpha, p)
            if job.id == picked {
                p.ink(0.7).setStroke()
                let ring = NSBezierPath(rect: rect.insetBy(dx: -2.5, dy: -2.5))
                ring.lineWidth = pixel
                ring.stroke()
            }
            segments.append((rect.insetBy(dx: -3, dy: -4), job, pipeline))
        }
    }

    /// A state as a square dot, pixel art's circle: filled when done, a
    /// frame when queued, pulsing while it runs.
    private func drawDot(_ state: CIState, in rect: CGRect, glow: Double, alpha: CGFloat, _ p: ChangesView.Palette) {
        let hollow = state == .queued || state == .skipped || state == .cancelled
        let part: IconPart = hollow ? .ciQueued : .ciJob
        if let icons, let rows = icons.rows(part) {
            // The sheet's shape, in the state's colour; a running job still
            // pulses round it.
            let tint: NSColor =
                state == .running
                ? p.accent : colour(state, p).withAlphaComponent(state == .queued || !hollow ? 1 : 0.6)
            let pixel = PixelArt.pixel(1, scale: window?.backingScaleFactor ?? 2)
            let size = PixelArt.size(of: rows, pixel: pixel)
            let origin = CGPoint(
                x: (rect.midX - size.width / 2).rounded(), y: (rect.midY - size.height / 2).rounded())
            PixelArt.draw(
                rows, colours: ThemeIcons.tones(tint.withAlphaComponent(tint.alphaComponent * alpha)), at: origin,
                pixel: pixel)
            if state == .running {
                let pulse = [0, 1, 2, 1][Int(stripePhase) / 3 % 4]
                p.accent.withAlphaComponent(0.35 * alpha).setStroke()
                let halo = NSBezierPath(rect: rect.insetBy(dx: -CGFloat(pulse) - 1, dy: -CGFloat(pulse) - 1))
                halo.lineWidth = 1
                if pulse > 0 { halo.stroke() }
            }
            return
        }
        switch state {
        case .queued, .skipped, .cancelled:
            colour(state, p).withAlphaComponent(state == .queued ? 0.9 * alpha : 0.6 * alpha).setStroke()
            let frame = NSBezierPath(rect: rect.insetBy(dx: 1, dy: 1))
            frame.lineWidth = 2
            frame.stroke()
        case .running:
            // A pulse in three steps, as pixel art moves.
            let pulse = [0, 1, 2, 1][Int(stripePhase) / 3 % 4]
            p.accent.withAlphaComponent(alpha).setFill()
            rect.fill()
            p.accent.withAlphaComponent(0.35 * alpha).setStroke()
            let halo = NSBezierPath(rect: rect.insetBy(dx: -CGFloat(pulse) - 1, dy: -CGFloat(pulse) - 1))
            halo.lineWidth = 1
            if pulse > 0 { halo.stroke() }
        default:
            colour(state, p).withAlphaComponent(alpha).setFill()
            rect.fill()
        }
        if glow > 0 {
            p.ink.withAlphaComponent(0.6 * glow).setFill()
            CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 2).fill()
        }
    }

    /// The picked job as a clock face of its steps: one dot per step around
    /// the ring from twelve, finished ones filled, the current one pulsing,
    /// and an arc as far round as the job has got. GitLab reports no steps,
    /// so there the dots are the pipeline's jobs.
    private func drawClock(_ job: CIJob, in pipeline: CIPipeline, at y: CGFloat, date: Date, _ p: ChangesView.Palette) {
        let ticks = ticks(for: job, in: pipeline)
        let title = NSMutableAttributedString(
            string: Untrusted.text(job.name, limit: 50),
            attributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .semibold), .foregroundColor: p.ink(0.85)])
        title.append(
            NSAttributedString(
                string: "  " + (job.steps.isEmpty ? "jobs" : "steps"),
                attributes: [.font: NSFont.systemFont(ofSize: 10.5), .foregroundColor: p.ink(0.4)]))
        title.draw(
            with: CGRect(x: pad, y: y, width: bounds.width - pad * 2, height: 16),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        guard !ticks.isEmpty else { return }

        let centre = CGPoint(x: bounds.midX, y: y + 20 + clockSize / 2)
        let radius = clockSize / 2 - 12
        let track = NSBezierPath()
        track.appendArc(withCenter: centre, radius: radius, startAngle: 0, endAngle: 360)
        track.lineWidth = 3
        p.ink(0.10).setStroke()
        track.stroke()

        // The arc: every finished tick, and part of the current one --
        // more the longer it has run, never reaching the next dot, since
        // how long it will take is not known.
        let per = 360 / CGFloat(ticks.count)
        let done = ticks.filter { !$0.state.isActive && $0.state != .queued }.count
        let current = ticks.firstIndex { $0.state == .running }
        func arc(from: CGFloat, to: CGFloat, colour: NSColor) {
            guard to > from else { return }
            let path = NSBezierPath()
            // Twelve o'clock, going round clockwise in a flipped view.
            path.appendArc(withCenter: centre, radius: radius, startAngle: from - 90, endAngle: to - 90)
            path.lineWidth = 3
            colour.setStroke()
            path.stroke()
        }
        let failed = ticks.contains { $0.state == .failed }
        arc(from: 0, to: per * CGFloat(done), colour: failed ? p.removed.withAlphaComponent(0.7) : p.added)
        if let current, let started = ticks[current].startedAt {
            let elapsed = date.timeIntervalSince(started)
            let share = CGFloat(min(0.9, elapsed / (elapsed + 45)))
            arc(from: per * CGFloat(current), to: per * (CGFloat(current) + share), colour: p.accent)
        }

        for (index, tick) in ticks.enumerated() {
            let angle = (CGFloat(index) * per - 90) * .pi / 180
            let point = CGPoint(x: centre.x + cos(angle) * radius, y: centre.y + sin(angle) * radius)
            let rect = CGRect(x: (point.x - 5).rounded(), y: (point.y - 5).rounded(), width: 10, height: 10)
            (p.paper.blended(withFraction: 0.035, of: p.ink) ?? p.paper).setFill()
            rect.insetBy(dx: -2, dy: -2).fill()
            drawDot(tick.state, in: rect, glow: 0, alpha: 1, p)
            stepDots.append(
                (
                    rect.insetBy(dx: -4, dy: -4), tick.name, tick.state, tick.number, tick.startedAt, tick.finishedAt,
                    tick.job, pipeline
                ))
        }

        let count = NSAttributedString(
            string: "\(done)/\(ticks.count)",
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 17, weight: .semibold), .foregroundColor: p.ink(0.88),
            ])
        let countSize = count.size()
        count.draw(at: CGPoint(x: centre.x - countSize.width / 2, y: centre.y - countSize.height + 2))
        if let elapsed = job.duration(at: date) {
            let time = NSAttributedString(
                string: Duration.seconds(Int(elapsed)).formatted(
                    .units(allowed: [.minutes, .seconds], width: .narrow)),
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                    .foregroundColor: job.state == .running ? p.accent : p.ink(0.45),
                ])
            let timeSize = time.size()
            time.draw(at: CGPoint(x: centre.x - timeSize.width / 2, y: centre.y + 3))
        }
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
            rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, hoversWhile], owner: self, userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let dot = stepDots.first(where: { $0.rect.contains(point) }) {
            var parts = [
                "\(dot.job.steps.isEmpty ? "job" : "step") \(dot.number)", Untrusted.text(dot.name, limit: 80),
                dot.state.rawValue,
            ]
            if let started = dot.startedAt {
                let seconds = Int((dot.finishedAt ?? now()).timeIntervalSince(started))
                parts.append(
                    Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .narrow)))
            }
            parts.append(dot.state == .failed ? "click for its log" : "click to open it")
            toolTip = parts.joined(separator: " · ")
            NSCursor.pointingHand.set()
        } else if let hit = segments.first(where: { $0.rect.contains(point) }) {
            toolTip = describe(hit.job) + " · click to put it on the clock"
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
        if let dot = stepDots.first(where: { $0.rect.contains(point) }) {
            // A failed step's log in a split; any other step's page, at
            // that step where the forge can link to one.
            if dot.state == .failed, showLog(of: dot.job, in: dot.pipeline) { return }
            if !dot.job.steps.isEmpty, let url = dot.job.url,
                let anchored = URL(string: url.absoluteString + "#step:\(dot.number):1")
            {
                open(anchored)
            } else {
                open(dot.job.url ?? dot.pipeline.url)
            }
        } else if let hit = segments.first(where: { $0.rect.contains(point) }) {
            pickedJob = hit.job.id
            needsDisplay = true
            onChange?()
        } else if let hit = names.first(where: { $0.rect.contains(point) }) {
            open(hit.pipeline.url)
        } else if reviewRect?.contains(point) == true {
            open(status?.review?.url)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let pipeline =
            segments.first(where: { $0.rect.contains(point) })?.pipeline
            ?? stepDots.first(where: { $0.rect.contains(point) })?.pipeline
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
