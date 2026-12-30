import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Metal
import QuartzCore
import TTYAttention
import TTYChanges
import TTYEditor
import TTYPty
import TTYRender
import TTYSession
import TTYTheme
import TTYVT
import UniformTypeIdentifiers

/// A live terminal surface: a Metal layer, a display link, and keyboard input.
///
/// The frame loop is demand-driven rather than free-running. A terminal is
/// idle almost all the time, and a pane redrawing at the display's rate while
/// nothing changes is pure battery drain. A frame is drawn when output has
/// arrived, when an effect is still animating, or when something structural
/// changed; with none of those the display link is paused, since even a tick
/// that draws nothing wakes the CPU.
@MainActor
public final class TerminalView: NSView {
    public let session: TerminalSession
    public private(set) var renderer: TerminalRenderer
    let frameState: FrameState
    private let keyEncoder: KeyEncoder
    private let mouseEncoder: MouseEncoder
    private let selectionGesture: SelectionGesture
    /// Fractional scroll accumulated from a trackpad, which delivers motion
    /// in pixels rather than lines.
    private var scrollAccumulator: CGFloat = 0

    private var displayLink: CADisplayLink?
    /// The glyphs and atlas this pane draws with, shared with every pane of
    /// the same typography. Swapping them is the expensive half of applying a
    /// theme, so it only happens when what decides glyph pixels changed.
    public private(set) var glyphs: SharedGlyphs

    /// Set from the pty's read queue when output has been applied, cleared on
    /// the main thread when a frame is drawn.
    private let demand = FrameDemand()
    /// When the last content change happened, so the glow can go on fading
    /// after the terminal goes quiet. Uptime, which a clock change leaves be.
    private var lastChange = -TimeInterval.infinity
    /// When the last frame was drawn, on the same clock.
    private var lastFrame = -TimeInterval.infinity
    /// Whether the last frame drawn still showed a glow, so another is owed.
    private(set) var isGlowFading = false
    /// Frames drawn so far, for a test to count.
    private(set) var framesDrawn = 0
    /// Asks for a frame, and wakes the loop to draw it.
    var needsRedraw = true {
        didSet { if needsRedraw { wakeFrameLoop() } }
    }

    /// Cmd-F's search and its bar, while open. Driven from
    /// `TerminalView+Search.swift`.
    var search: TerminalSearch?
    var findBar: FindBar?

    /// Whether the pointer is showing a hand for a link under it.
    var showsLinkPointer = false

    /// What an input method is composing and has not committed, shown at the
    /// cursor. Driven from `TerminalView+TextInput.swift`.
    var markedText = NSAttributedString()
    var preedit: PreeditView?
    /// Text an input method committed during the key event being handled;
    /// nil outside one.
    var committedDuringKey: [String]?

    /// How long after a frame the glow asks for the next: a thirtieth of a
    /// second, less a little so that the display's beat nearest to it is not
    /// missed. Nothing but the fade waits for this.
    private static let glowFrameInterval: TimeInterval = 1.0 / 30 - 0.005

    /// How long to keep drawing after the last change when effects are on.
    /// Past this the recency term has decayed to nothing and there is nothing
    /// left to animate.
    private var effectTail: TimeInterval {
        guard renderer.options.effectsEnabled, renderer.options.glowStrength > 0
        else { return 0 }
        // exp(-decay * t) below ~1/255 is invisible at 8-bit colour.
        return TimeInterval(5.6 / max(0.1, renderer.options.glowDecay))
    }

    private var metalLayer: CAMetalLayer {
        layer as! CAMetalLayer
    }

    /// The surface's size in device pixels.
    ///
    /// Falls back to the view's own bounds, because the layer has no drawable
    /// size until the view is in a window -- and a click can be handled before
    /// that, which would otherwise hand the selection gesture a zero-height
    /// surface and get nothing back.
    private var surfaceSizeInPixels: CGSize {
        let drawable = metalLayer.drawableSize
        if drawable.width > 0, drawable.height > 0 { return drawable }
        return CGSize(
            width: bounds.width * backingScale, height: bounds.height * backingScale
        )
    }

    /// Device pixels per point for the display this view is on.
    ///
    /// Not the font stack's scale: those agree for an outline font rasterized
    /// for Retina, but a bitmap or pixelized provider rasterizes at 1x on
    /// purpose and is magnified afterwards. Using the font's scale to convert
    /// points then sizes the window as if the display were 1x, and the grid
    /// comes out twice as wide as asked for.
    var backingScale: CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    public init(
        session: TerminalSession,
        glyphs: SharedGlyphs,
        options: TerminalRenderer.Options
    ) throws {
        self.session = session
        self.glyphs = glyphs
        self.renderer = try TerminalRenderer(resources: glyphs.resources, options: options)
        self.frameState = try FrameState()
        self.keyEncoder = try KeyEncoder()
        self.mouseEncoder = try MouseEncoder()
        self.selectionGesture = try SelectionGesture()
        // Whether two clicks are a double click is the platform's decision,
        // and the user's: this follows the setting in System Settings.
        selectionGesture.repeatInterval =
            UInt64(NSEvent.doubleClickInterval * 1_000_000_000)

        let surface = renderer.surfaceSize(
            columns: session.size.columns, rows: session.size.rows
        )
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        super.init(
            frame: NSRect(
                x: 0, y: 0,
                width: Double(surface.width) / scale,
                height: Double(surface.height) / scale
            ))

        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize

        let wake: @Sendable () -> Void = { [weak self] in
            MainActor.assumeIsolated { self?.wakeFrameLoop() }
        }
        session.setOutputAppliedHandler { [demand] in
            guard demand.noteOutput() else { return }
            // A run loop block, not a main-queue one: the main queue stands
            // still under a modal alert that was opened from it, and the
            // panes behind the alert would freeze.
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue, wake)
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        session.setRenderHoldHandler { [frameState] terminal, held in frameState.setHeld(held, by: terminal) }

        // Events arrive on the read queue in batches; attention is main-actor
        // state, so each batch hops once.
        session.setEventHandler { [weak self] events in
            Task { @MainActor in self?.receive(events) }
        }
        session.setFocusReportingRequestedHandler { [weak self] in
            Task { @MainActor in self?.answerFocusReportingRequest() }
        }
    }

    // MARK: - Attention

    /// What scripts and agents call this pane through the control socket,
    /// and what its programs find in `SCRY_PANE_ID`.
    public var controlID: String?
    /// The pane whose program opened this one through the control socket:
    /// an agent starting a dev server or tests beside itself. Its tab lists
    /// the pane as a row under its name.
    public weak var openedBy: TerminalView?

    /// Whether this is its tab's companion: the user's own terminal, whose
    /// commands the tab's agents may read and never type into. Set through
    /// `PaneContainerView.makeCompanion`, which keeps it to one a tab; set
    /// directly only to restore a saved tab.
    public var isCompanion = false {
        didSet { if isCompanion != oldValue { companionChanged() } }
    }
    /// Called when the pane becomes or stops being a companion, is read,
    /// or an agent starts or stops in it: what its marks show.
    var onCompanionChanged: ((TerminalView) -> Void)?
    /// What a companion keeps back. Holds the values it has learned are
    /// secret for as long as the pane is a companion.
    var companionFilter = CompanionFilter()
    /// When an agent last read this companion, for the flash that says so.
    public internal(set) var companionReadAt: Date?

    /// The theme the window gave this pane, kept for when a rule's lets go.
    private(set) var windowTheme: ResolvedTheme?

    /// Whether this pane needs the user, and why.
    public private(set) var attention = PaneAttention()

    /// What happened here while the user was away, for the recap card and
    /// the activity card's last turn.
    public internal(set) var journal = PaneJournal()
    /// When its agent worked and waited, for the sidebar's trail.
    var trail = ActivityTrail()

    /// Whether coming back to the pane shows what was missed.
    public var showsRecaps = true

    var writeWatcher: RepositoryWatcher?
    var writeWatchRoot: String?
    var recapCard: RecapCardView?

    /// A file link was followed: true when something in the window opened
    /// it, as the editor does for a text file.
    public var onOpenFile: ((URL, FileLocation?) -> Bool)?

    /// Whether a followed file link opens in the editor beside the pane
    /// (the `file-links` setting) rather than in the file's own app.
    public var opensFilesInEditor = true

    /// Called whenever ``attention`` changes. `raised` is true when the
    /// change was a new alert worth more than a badge.
    public var onAttentionChanged: ((TerminalView, _ raised: Bool) -> Void)?

    /// How many times the user has typed, pasted or dictated into this
    /// pane. Text typed for them (`send(afterPrompt:)`) does not count: a
    /// scheduled run's tab nobody typed into is still the scheduler's to
    /// close.
    public internal(set) var userInputCount = 0

    /// Whether the user has moved the viewport since they last typed. It may
    /// be back at the bottom by itself; what matters is only that typing with
    /// this false need not visit the terminal to look.
    var isScrolledBack = false

    /// What a program typed here that has yet to start anything.
    var expectedWork = ExpectedWork()

    /// The conversation put at this pane's prompt when it was restored.
    var offeredConversation: OfferedConversation?

    /// The file its history is saved in: the same one for as long as it is
    /// open, so a save can keep what has not changed.
    let historyName = UUID().uuidString + ".vt"

    /// How many times the shell has said its line editor is reading input
    /// (OSC 133;B): the moment typed text reaches it rather than whatever
    /// runs before it.
    public private(set) var inputMarks = 0

    /// Where this pane is: the folder of the agent running in it, else what
    /// the shell reported (OSC 7), else what the kernel says the foreground
    /// process's directory is.
    ///
    /// The agent comes first because the shell's report is from before it
    /// started: an agent that moves into a worktree of its own changes its
    /// process's directory, and the shell waiting behind it says nothing.
    public var currentDirectory: String? {
        if attention.agent != nil, let place = agentDirectory { return place }
        if let reported = session.withTerminal({ $0.workingDirectory }),
            let path = TabDetails.path(fromReported: reported)
        {
            return path
        }
        return session.process.workingDirectory
    }

    /// The foreground program's directory, when that program can be the
    /// agent: not the shell itself, nor an ssh whose agent is on another
    /// machine.
    private var agentDirectory: String? {
        guard session.process.foregroundProcess != nil,
            remoteHost(foreground: session.process.foregroundCommandLine) == nil
        else { return nil }
        return session.process.workingDirectory
    }

    /// Whether the user is looking at this pane right now: its window is key,
    /// the app is frontmost, and it has focus.
    public var isVisibleToUser: Bool {
        guard let window else { return false }
        return window.isKeyWindow && NSApp.isActive && window.firstResponder === self
    }

    /// Applies a batch of terminal events. `visible` overrides the real
    /// answer, for tests that have no key window to give.
    func receive(_ events: [TerminalEvent], visible: Bool? = nil) {
        let looking = visible ?? isVisibleToUser
        let now = ProcessInfo.processInfo.systemUptime
        let before = attention
        var raised = false
        for event in events {
            if attention.apply(event, visible: looking, now: now) { raised = true }
            if case .command(.inputStarted) = event { inputMarks += 1 }
            if case .command(.outputStarted) = event { expectedWork.started() }
            // Bursts fire seen or not: the user may be looking right at it.
            let trigger: TerminalRenderer.Options.ParticleTrigger? =
                switch event {
                case .bell: .bell
                // An unknown status is neither: a shell that reports none would
                // otherwise celebrate every command.
                case .command(.finished(exitCode: let code?)): code == 0 ? .success : .failure
                default: nil
                }
            if let trigger, renderer.emitParticles(trigger, atCell: cursorCell) {
                needsRedraw = true
            }
        }
        if raised, renderer.emitParticles(.alert, atCell: cursorCell) { needsRedraw = true }
        attentionMoved(from: before, raised: raised)
    }

    /// Notes background output since the last poll. Polled by the tab host,
    /// on the same beat as titles.
    func pollActivity(visible: Bool? = nil) {
        if isFocusedForReporting { refreshSecureInput() }
        guard session.takeOutputActivity() else { return }
        let before = attention
        attention.noteOutput(visible: visible ?? isVisibleToUser)
        attentionMoved(from: before, raised: false)
    }

    /// Reads the title for a coding agent's turn. Polled by the tab host on
    /// the same beat: a title arrives silently, and an agent's spinner
    /// turns faster than anything here needs to see.
    func pollTitle(visible: Bool? = nil) {
        let title = session.withTerminal { $0.title }
        let before = attention
        let raised = attention.noteTitle(
            title, visible: visible ?? isVisibleToUser,
            now: ProcessInfo.processInfo.systemUptime)
        attentionMoved(from: before, raised: raised)
    }

    /// A key went to the program, which may have answered an agent's question.
    private func noteInput() {
        userInputCount += 1
        returnToBottom()
        dismissRecap()
        let before = attention
        attention.noteInput(now: ProcessInfo.processInfo.systemUptime)
        attentionMoved(from: before, raised: false)
    }

    /// Where the cursor is now, asked of the terminal rather than remembered
    /// from the last frame: a pane in a hidden tab draws no frames, and its
    /// bell still needs somewhere to burst from.
    var cursorCell: (column: Int, row: Int) {
        session.withTerminal { $0.cursorPosition }
    }

    /// The user looked at this pane.
    public func markAttentionSeen() {
        noteUserReturned()
        let before = attention
        attention.markSeen()
        attentionMoved(from: before, raised: false)
    }

    public override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        // Focus moves before the window is key while a window opens, so only
        // count it as looking when the user can actually see the pane.
        if accepted, window?.isKeyWindow == true, NSApp.isActive {
            markAttentionSeen()
            reportFocus(true)
        }
        return accepted
    }

    public override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { reportFocus(false) }
        return accepted
    }

    // MARK: - Focus reporting

    /// Whether the user was looking at this pane at the last change.
    ///
    /// Tracks the user rather than what was last sent, and moves whether or
    /// not the mode is set. Comparing with the last report would swallow the
    /// first "lost" a new program is owed when the one before it heard "lost"
    /// too and quit while the user was away.
    private(set) var isFocusedForReporting = false

    /// The app's one switch for keeping the keyboard to itself.
    var secureInput = SecureInput.shared

    /// The request (``TerminalSession/focusReportingRequest``) the last
    /// report went out under. The request's own answer arrives by a main-actor
    /// hop, so the user can leave in between; a request already told
    /// something is not told it again.
    private var answeredFocusRequest: Int?

    /// Tells a program that asked (mode 1004) that the user came or went.
    ///
    /// The caller says which, because `isVisibleToUser` still answers true
    /// during `resignFirstResponder`: the window goes on naming the view that
    /// is resigning until the call returns. This is not a keystroke, so it
    /// does not go by `noteInput`: looking at an agent's question is not
    /// answering it.
    func reportFocus(_ focused: Bool) {
        guard focused != isFocusedForReporting else { return }
        if !focused { noteUserLeft() }
        isFocusedForReporting = focused
        refreshSecureInput()
        sendFocusReport()
    }

    /// A program just turned focus reporting on: tell it where focus is now.
    /// Reports otherwise come only with a change, so
    /// a program that asks while the user is away would believe it had focus
    /// until they came back and left again.
    func answerFocusReportingRequest() {
        guard let request = session.focusReportingRequest,
            request != answeredFocusRequest
        else { return }
        sendFocusReport()
    }

    private func sendFocusReport() {
        guard let request = session.focusReportingRequest,
            let bytes = try? (isFocusedForReporting ? FocusEvent.gained : .lost).encoded()
        else { return }
        answeredFocusRequest = request
        try? session.send(bytes)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    // MARK: - Layer

    public override func makeBackingLayer() -> CALayer {
        let layer = CAMetalLayer()
        layer.device = renderer.device
        layer.pixelFormat = .bgra8Unorm
        // We only ever write the drawable, never read it back, which lets
        // Metal skip preserving its contents between frames.
        layer.framebufferOnly = true
        layer.isOpaque = true
        return layer
    }

    public override var wantsUpdateLayer: Bool { true }
    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Whatever window it was made for: a view can move straight from one
        // to another, and a link left behind would never be paused again.
        displayLink?.invalidate()
        displayLink = nil
        guard window != nil else {
            // Removing the first responder from its window does not call
            // `resignFirstResponder`.
            reportFocus(false)
            return
        }
        updateScaleFactor()
        synchronizeSize()

        // CADisplayLink from the view, so the cadence follows whichever
        // display the window is actually on.
        let link = displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        displayLink = link
        // Output may have arrived with no link to draw it.
        wakeFrameLoop()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateScaleFactor()
    }

    /// Moves to glyphs rasterized for the new scale when the window moves
    /// between displays with different scale factors. Glyphs are rasterized at
    /// device pixels, so a stale atlas would be visibly soft on a Retina
    /// display and chunky going the other way.
    ///
    /// A pixel mode rasterizes at 1x whatever the display -- re-rasterizing a
    /// bitmap font for Retina is exactly the blurry enlargement pixel art
    /// exists to avoid -- so for one this finds the glyphs already in use.
    private func updateScaleFactor() {
        guard let window else { return }
        let scale = window.backingScaleFactor
        metalLayer.contentsScale = scale

        do {
            let rescaled = try SharedGlyphs.lookUp(glyphs.typography, displayScale: scale)
            guard rescaled !== glyphs else { return }
            renderer = try TerminalRenderer(resources: rescaled.resources, options: renderer.options)
            glyphs = rescaled
            synchronizeSize()
        } catch {
            // Keep the old renderer; a wrong scale factor is much better than
            // no terminal.
            NSLog("could not rebuild the renderer for scale \(scale): \(error)")
        }
    }

    // MARK: - Sizing

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        // The one caller that streams: a window, divider or tab bar being
        // dragged moves the frame once per step.
        synchronizeSize(coalescing: true)
        placeFindBar()
        layoutRecapCard()
    }

    public override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        // The drag is over; nothing more is coming to coalesce with.
        if let held = resizes.flush(at: Date()) { apply(held) }
    }

    /// The grid and cell size the tty and terminal are told about.
    struct Geometry: Equatable {
        var size: PtySize
        var cellWidthPx: Int
        var cellHeightPx: Int
    }

    /// When resizes reach the program; see ``ResizeCoalescer``.
    private var resizes = ResizeCoalescer<Geometry>()
    private var resizeTimer: Timer?

    /// Whether a resize is being held back from the program.
    var hasPendingResize: Bool { resizes.pending != nil }

    /// Matches the drawable, the terminal and the tty to the view's size.
    ///
    /// The drawable follows at once, so the window tracks the pointer; the
    /// renderer draws the grid it has into it. The tty and terminal follow
    /// through the coalescer when `coalescing`, and at once otherwise: a new
    /// font or scale changes the cell, and the grid must agree with it now.
    private func synchronizeSize(coalescing: Bool = false) {
        guard window != nil else { return }
        let scale = backingScale
        let pixelWidth = max(1, Int((bounds.width * scale).rounded()))
        let pixelHeight = max(1, Int((bounds.height * scale).rounded()))

        let drawableSize = CGSize(width: pixelWidth, height: pixelHeight)
        if metalLayer.drawableSize != drawableSize {
            metalLayer.drawableSize = drawableSize
        }

        let grid = renderer.gridSize(width: pixelWidth, height: pixelHeight)
        // The cell as drawn: a pixel-art theme magnifies it, and the mouse's
        // pixel reports (mode 1016) count magnified pixels, so a size
        // report in native ones would disagree with them.
        let cell = renderer.scaledCellSize
        let geometry = Geometry(
            size: PtySize(
                columns: grid.columns,
                rows: grid.rows,
                cellWidthPx: cell.width,
                cellHeightPx: cell.height
            ),
            cellWidthPx: cell.width,
            cellHeightPx: cell.height
        )
        needsRedraw = true

        guard coalescing else {
            resizeTimer?.invalidate()
            resizeTimer = nil
            _ = resizes.flush(at: Date())
            apply(geometry)
            return
        }
        switch resizes.request(geometry, at: Date()) {
        case .apply(let now):
            apply(now)
        case .hold(let until):
            resizeTimer?.invalidate()
            // Common modes: a live window resize runs the event-tracking
            // mode, and a default-mode timer would wait for the drag to end.
            let timer = Timer(fire: until, interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.resizeTimerFired() }
            }
            RunLoop.main.add(timer, forMode: .common)
            resizeTimer = timer
        }
    }

    private func resizeTimerFired() {
        resizeTimer = nil
        if let held = resizes.due(at: Date()) { apply(held) }
    }

    /// Tells the tty and the terminal, if they do not already agree.
    private func apply(_ geometry: Geometry) {
        guard session.size != geometry.size else { return }
        do {
            try session.resize(
                geometry.size,
                cellWidthPx: geometry.cellWidthPx,
                cellHeightPx: geometry.cellHeightPx
            )
        } catch {
            NSLog("resize failed: \(error)")
        }
        needsRedraw = true
    }

    /// The window size that exactly fits the current grid, in points.
    public func fittingSize(columns: Int, rows: Int) -> NSSize {
        let surface = renderer.surfaceSize(columns: columns, rows: rows)
        return NSSize(
            width: Double(surface.width) / backingScale,
            height: Double(surface.height) / backingScale
        )
    }

    /// One cell's size in points, which is what the window snaps resizes to.
    public var cellSizeInPoints: NSSize {
        let cell = renderer.scaledCellSize
        return NSSize(
            width: Double(cell.width) / backingScale,
            height: Double(cell.height) / backingScale
        )
    }

    deinit {
        // A search keeps state inside its terminal and releases it when freed,
        // so freeing one is terminal access like any other and takes the lock:
        // the pty's reader may still be writing to this terminal. Views are
        // released on the main thread, which is what makes this assumption
        // safe.
        MainActor.assumeIsolated {
            resizeTimer?.invalidate()
            holdTimer?.invalidate()
            glowTimer?.invalidate()
            guard search != nil else { return }
            session.withTerminal { _ in search = nil }
        }
    }

    // MARK: - Frame loop

    /// Wakes the loop when the render hold in force runs out. Letting go is
    /// output, but a program that crashed holding the screen prints nothing.
    private var holdTimer: Timer?
    /// Wakes the loop for the next frame of a fading glow.
    private var glowTimer: Timer?

    /// Whether the display link is paused, with nothing to draw.
    private(set) var isFrameLoopAsleep = false

    /// Resumes the display link, whose next tick draws what is wanted. A
    /// resumed link ticks as soon as one that never stopped, so there is no
    /// latency to save by keeping it running for a while.
    private func wakeFrameLoop() {
        guard isFrameLoopAsleep else { return }
        isFrameLoopAsleep = false
        glowTimer?.invalidate()
        glowTimer = nil
        demand.wake()
        displayLink?.isPaused = false
    }

    /// Pauses the display link until something asks for a frame: output,
    /// `needsRedraw`, the glow's next frame, or the end of a render hold.
    private func restFrameLoop() {
        guard demand.sleep() else { return }
        isFrameLoopAsleep = true
        displayLink?.isPaused = true
        if isFocusedForReporting { refreshSecureInput() }

        glowTimer?.invalidate()
        glowTimer = nil
        if isGlowFading {
            let remaining = max(0, glowFrameDue - ProcessInfo.processInfo.systemUptime)
            let timer = Timer(timeInterval: remaining, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.wakeFrameLoop() }
            }
            RunLoop.main.add(timer, forMode: .common)
            glowTimer = timer
        }

        // One timer at a time. A later hold ends later, so the timer in
        // force comes early for it, and the tick it wakes sets the next.
        guard holdTimer == nil, let remaining = frameState.holdTimeRemaining else { return }
        let timer = Timer(timeInterval: remaining, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.holdTimer = nil
                self?.wakeFrameLoop()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        holdTimer = timer
    }

    /// When the glow next wants a frame: at its own pace, and once it is over,
    /// or what is left of it would stay on screen.
    private var glowFrameDue: TimeInterval {
        min(lastFrame + Self.glowFrameInterval, max(lastFrame, lastChange + effectTail))
    }

    /// One beat of the display link. Internal so a test can stand in for a
    /// display.
    @objc func tick() {
        let hadOutput = demand.takeOutput()
        let now = ProcessInfo.processInfo.systemUptime
        if hadOutput {
            lastChange = now
            if isFocusedForReporting { refreshSecureInput() }
        }

        if frameState.holdHasExpired {
            session.withTerminal { $0.endRenderHold() }
            frameState.ignoreHold()
            needsRedraw = true
            // What it held is new on screen now, and glows from now.
            lastChange = now
        }
        // Particles keep the loop drawing only while one is alive. A glow
        // alone draws at its own pace and sleeps between: under output that
        // never lets it finish, a frame every beat was most of what the pane
        // cost.
        let wanted = hadOutput || needsRedraw || renderer.particlesAnimating
        guard wanted || (isGlowFading && now >= glowFrameDue) else { return restFrameLoop() }
        needsRedraw = false

        do {
            // The only part that needs the terminal. The pty's reader is
            // blocked for exactly this long.
            try readTerminal()

            // No drawable to be had (the window is off screen or the pool is
            // spent): the state stays dirty, and the next tick draws it.
            guard let drawable = metalLayer.nextDrawable() else {
                needsRedraw = true
                return
            }
            try frameState.withState { state in
                try renderer.draw(state, into: drawable.texture, drawable: drawable)
            }
            framesDrawn += 1
            lastFrame = now
            isGlowFading = now < lastChange + effectTail
        } catch {
            NSLog("frame failed: \(error)")
        }
        // The beat after a frame of the fade would find nothing to do. One
        // is left to look after output, since more often follows.
        if !wanted, !needsRedraw { restFrameLoop() }
    }

    /// The program running in this pane, other than the shell waiting at
    /// its prompt: what closing the pane would interrupt.
    public var runningProgram: String? { session.process.foregroundProgram }

    // MARK: - Input

    public override func keyDown(with event: NSEvent) {
        interpretKey(event)
    }

    public override func keyUp(with event: NSEvent) {
        // Only reaches the program under the Kitty keyboard protocol; the
        // encoder returns nothing otherwise.
        handle(event, action: .release)
    }

    /// Encodes one key event and sends it to the program.
    ///
    /// Public so the input path can be exercised without a window: a test can
    /// synthesize an NSEvent and assert what the program received, which is
    /// the only way to check this end to end short of driving a real keyboard.
    @discardableResult
    public func handle(
        _ event: NSEvent, action: KeyEncoder.Action, text: String? = nil, composing: Bool = false
    ) -> Bool {
        // Command combinations belong to the app's menus, not the terminal.
        guard !event.modifierFlags.contains(.command) else { return false }

        // Sync inside the lock: a program can switch application cursor mode
        // between one keystroke and the next, and the encoding depends on it.
        let bytes: [UInt8]? = session.withTerminal { terminal in
            keyEncoder.sync(with: terminal)
            return keyEncoder.encode(event, action: action, text: text, composing: composing)
        }
        guard let bytes, !bytes.isEmpty else { return false }

        do {
            // Straight to the pty. The program decides what gets echoed --
            // painting keystrokes locally is how a terminal shows text that a
            // password prompt meant to hide.
            try session.send(bytes)
            // A burst at the cursor, when the theme has one. The program
            // still decides what is echoed; this marks that a key went in.
            if action != .release, emitKeyParticles(for: event) { needsRedraw = true }
            if action == .press { noteInput() }
            return true
        } catch {
            NSLog("could not send input: \(error)")
            return false
        }
    }

    /// Return and Backspace get bursts of their own when the theme gives
    /// them one; every other key, and those two without, get typing's.
    private func emitKeyParticles(for event: NSEvent) -> Bool {
        let cell = cursorCell
        let own: TerminalRenderer.Options.ParticleTrigger? =
            switch event.keyCode {
            case 36, 76: .enter  // Return, keypad Enter
            case 51, 117: .erase  // Delete (backspace), forward delete
            default: nil
            }
        if let own, renderer.emitParticles(own, atCell: cell) { return true }
        return renderer.emitParticles(.typing, atCell: cell)
    }

    /// Renders the current terminal contents to an image, offscreen.
    ///
    /// Not a screen capture: the app draws itself with the same renderer the
    /// window uses, so this works with no screen-recording permission and
    /// captures exactly the surface rather than whatever is composited over it.
    public func captureImage() throws -> CGImage {
        try readTerminal()
        return try frameState.withState { try renderer.renderImage($0) }
    }

    /// Everything a frame needs from the terminal, in one visit under its
    /// lock: the render state, and Find's matches, which are fed here so they
    /// follow the output that frame shows. While a program holds the screen
    /// there is nothing to read: the frame it wants up is already captured.
    private func readTerminal() throws {
        let size = session.size
        let (live, found) = try session.withTerminal { terminal -> (Bool, SearchProgress?) in
            guard try frameState.beginUpdate(from: terminal) else { return (false, nil) }
            return (true, refreshSearch(rows: size.rows, columns: size.columns))
        }
        guard live else { return }
        try frameState.endUpdate()
        guard let found else { return }
        // Outside the lock: the pty's reader waits for as long as it is held.
        findBar?.show(matches: found.matches, selected: found.selected, needle: found.needle)
        // A long scrollback is searched over several frames.
        if !found.caughtUp { needsRedraw = true }
    }

    /// Writes ``captureImage()`` to a PNG.
    public func capturePNG(to path: String) throws {
        let image = try captureImage()
        let url = URL(fileURLWithPath: path)
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil
            )
        else { throw CaptureError.couldNotWrite(path) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw CaptureError.couldNotWrite(path)
        }
    }

    public enum CaptureError: Error {
        case couldNotWrite(String)
    }

    // MARK: - Themes

    /// Applies the window's theme. A pane a theme rule chose another for
    /// keeps that one, laid over this, until the rule stops matching.
    public func apply(_ theme: ResolvedTheme) {
        windowTheme = theme
        present(ruleTheme ?? theme)
    }

    /// The theme a rule chose for what this pane is doing -- a production
    /// host, a directory -- over the window's; nil for the window's own.
    public var ruleTheme: ResolvedTheme? {
        didSet {
            guard let shown = ruleTheme ?? windowTheme else { return }
            present(shown)
        }
    }

    /// The theme shown, a rule's or the window's.
    public var theme: ResolvedTheme? { ruleTheme ?? windowTheme }

    /// Applies a theme to everything it controls, live.
    ///
    /// Colours land on the terminal so a theme changes what "red" means;
    /// padding, contrast, effects and role styles are renderer options; and
    /// typography rebuilds the font stack and atlas. Any of those can change
    /// the cell size, so the grid is re-derived afterwards and the program is
    /// told about it.
    private func present(_ theme: ResolvedTheme) {
        session.withTerminal { ThemeBridge.applyColors(theme, to: $0) }

        let typography = SharedGlyphs.Typography(theme)
        if typography != glyphs.typography {
            do {
                let restyled = try SharedGlyphs.lookUp(typography, displayScale: backingScale)
                renderer = try TerminalRenderer(
                    resources: restyled.resources,
                    options: ThemeBridge.rendererOptions(for: theme)
                )
                glyphs = restyled
            } catch {
                // A theme with an unloadable font should not take the
                // terminal down with it; keep rendering with what we have.
                NSLog("could not apply typography from theme '\(theme.name)': \(error)")
                renderer.options = ThemeBridge.rendererOptions(for: theme)
            }
        } else {
            renderer.options = ThemeBridge.rendererOptions(for: theme)
        }

        synchronizeSize()
        window?.contentResizeIncrements = cellSizeInPoints
        needsRedraw = true
    }

    // MARK: - Mouse

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        // Before the program sees it: Cmd-click is the terminal's even under
        // mouse tracking, or a link printed by a program that tracks the mouse
        // could never be opened.
        clickOpenedLink = openLink(at: event.locationInWindow, modifiers: event.modifierFlags)
        guard !clickOpenedLink else { return }
        guard !sendMouse(event, action: .press, button: .left) else { return }
        handleSelection(event, phase: .press)
    }

    public override func mouseDragged(with event: NSEvent) {
        guard !clickOpenedLink else { return }
        guard !sendMouse(event, action: .motion, button: .left) else { return }
        handleSelection(event, phase: .drag)
    }

    public override func mouseUp(with event: NSEvent) {
        guard !clickOpenedLink else { return }
        guard !sendMouse(event, action: .release, button: .left) else { return }
        handleSelection(event, phase: .release)
    }

    /// The press opened a link, so its drag and release are not a selection.
    private var clickOpenedLink = false

    public override func mouseMoved(with event: NSEvent) {
        updatePointer(at: event.locationInWindow, modifiers: event.modifierFlags)
        // Heard only by a program that asked for every motion (mode 1003);
        // the encoder says nothing under the other modes.
        sendMouse(event, action: .motion, button: nil)
    }

    public override func flagsChanged(with event: NSEvent) {
        // Pressing or letting go of Command over a link changes the pointer
        // without the mouse moving.
        if let window {
            updatePointer(at: window.mouseLocationOutsideOfEventStream, modifiers: event.modifierFlags)
        }
        super.flagsChanged(with: event)
    }

    public override func resetCursorRects() {
        addCursorRect(bounds, cursor: .iBeam)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerTracking { removeTrackingArea(pointerTracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self
        )
        addTrackingArea(area)
        pointerTracking = area
    }

    private var pointerTracking: NSTrackingArea?

    /// The viewport cell under a point in the window.
    func cell(atWindowPoint point: NSPoint) -> (column: Int, row: Int) {
        let local = convert(point, from: nil)
        let cell = renderer.scaledCellSize
        let padding = CGFloat(renderer.options.padding)
        return (
            column: max(0, Int((local.x * backingScale - padding) / CGFloat(cell.width))),
            row: max(0, Int((local.y * backingScale - padding) / CGFloat(cell.height)))
        )
    }

    // MARK: - Selection

    /// Drives the selection gesture, which owns click counting, word and line
    /// boundaries, and drag semantics.
    private func handleSelection(_ event: NSEvent, phase: SelectionGesture.Phase) {
        let position = surfacePosition(of: event)
        let cellSize = renderer.scaledCellSize
        let padding = renderer.options.padding
        let (column, row) = cell(atWindowPoint: event.locationInWindow)

        // NSEvent timestamps are seconds since boot; the gesture wants
        // nanoseconds, and uses them to tell a double click from two clicks.
        let time = UInt64(max(0, event.timestamp) * 1_000_000_000)

        let geometry = SelectionGesture.Geometry(
            columns: session.size.columns,
            cellWidth: cellSize.width,
            paddingLeft: padding,
            screenHeight: Int(surfaceSizeInPixels.height)
        )

        session.withTerminal { terminal in
            // A plain press with no drag clears whatever was selected, the
            // way clicking in any text view does.
            if phase == .press, terminal.hasSelection {
                terminal.clearSelection()
            }

            let selection = try? selectionGesture.handle(
                phase,
                terminal: terminal,
                column: column,
                row: row,
                position: (x: Double(position.x), y: Double(position.y)),
                geometry: geometry,
                time: time
            )
            if let selection {
                terminal.selection = selection
            }
        }
        needsRedraw = true
    }

    /// Where copy and paste go. A test gives a view its own, or running the
    /// tests would replace what the user had copied.
    var pasteboard = NSPasteboard.general

    /// Copies the selection, or does nothing when there is none.
    @discardableResult
    public func copySelection() -> Bool {
        guard let text = session.selectedText(), !text.isEmpty else { return false }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        return true
    }

    /// Pastes the clipboard into the program.
    ///
    /// Text that would be *run* rather than left on the command line is
    /// confirmed first -- that is the classic way a command gets hidden
    /// inside something that looks like one copied line. A newline does that
    /// unless the program asked for bracketed paste.
    public func paste() {
        guard let text = pasteboard.string(forType: .string),
            !text.isEmpty
        else { return }

        // Counted as the user's input whether or not it is confirmed: either
        // way they have acted in this pane.
        userInputCount += 1
        returnToBottom()
        do {
            if try session.paste(text) { return }
        } catch {
            NSLog("paste failed: \(error)")
            return
        }

        let alert = NSAlert()
        alert.messageText = "Paste this text?"
        alert.informativeText = """
            It contains a line break or a control sequence that can run it \
            immediately, rather than leaving it for you to review.
            """
        alert.addButton(withTitle: "Paste")
        alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .warning
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            // Allowed unsafe, it always pastes; the answer says nothing.
            _ = try session.paste(text, allowUnsafe: true)
        } catch {
            NSLog("paste failed: \(error)")
        }
    }

    public func selectAll() {
        session.withTerminal { terminal in
            if let selection = try? terminal.selectAll() {
                terminal.selection = selection
            }
        }
        needsRedraw = true
    }

    @objc public func copy(_ sender: Any?) { copySelection() }
    @objc public func paste(_ sender: Any?) { paste() }
    @objc public override func selectAll(_ sender: Any?) { selectAll() }

    public override func rightMouseDown(with event: NSEvent) {
        sendMouse(event, action: .press, button: .right)
    }

    public override func rightMouseDragged(with event: NSEvent) {
        sendMouse(event, action: .motion, button: .right)
    }

    public override func rightMouseUp(with event: NSEvent) {
        sendMouse(event, action: .release, button: .right)
    }

    public override func otherMouseDown(with event: NSEvent) {
        sendMouse(event, action: .press, button: .middle)
    }

    public override func otherMouseDragged(with event: NSEvent) {
        sendMouse(event, action: .motion, button: .middle)
    }

    public override func otherMouseUp(with event: NSEvent) {
        sendMouse(event, action: .release, button: .middle)
    }

    public override func scrollWheel(with event: NSEvent) {
        // A trackpad reports pixels; a wheel reports lines. Accumulate either
        // way and act on whole lines, so a slow trackpad drag still scrolls
        // smoothly rather than not at all.
        let delta: CGFloat =
            event.hasPreciseScrollingDeltas
            ? event.scrollingDeltaY / max(1, CGFloat(renderer.scaledCellSize.height) / backingScale)
            : event.scrollingDeltaY
        scrollAccumulator += delta

        let lines = Int(scrollAccumulator.rounded(.towardZero))
        guard lines != 0 else { return }
        scrollAccumulator -= CGFloat(lines)

        // Bytes for the program are built under the lock and sent after it:
        // the pty's reader waits for as long as the lock is held.
        enum Wheel {
            case send([UInt8])
            case scrolled
        }
        let wheel = session.withTerminal { terminal -> Wheel in
            // A program that asked for mouse events owns the wheel: that is
            // how vim scrolls its own buffer rather than the scrollback.
            if terminal.isMouseTrackingEnabled {
                mouseEncoder.sync(with: terminal)
                syncMouseGeometry()
                let button: MouseEncoder.Button = lines > 0 ? .scrollUp : .scrollDown
                var bytes: [UInt8] = []
                for _ in 0..<abs(lines) {
                    guard
                        let encoded = mouseEncoder.encode(
                            action: .press,
                            button: button,
                            position: surfacePosition(of: event),
                            modifiers: event.modifierFlags
                        )
                    else { break }
                    bytes += encoded
                }
                return .send(bytes)
            }

            // The alternate screen has no scrollback, so a wheel there is
            // conventionally translated into arrow keys for pagers like less
            // that never asked for mouse events. Encoded as keys, so a
            // program in application cursor mode or the Kitty keyboard
            // protocol hears the arrows it asked for.
            if terminal.isAlternateScreen {
                keyEncoder.sync(with: terminal)
                let key: Key = lines > 0 ? .arrowUp : .arrowDown
                let press = keyEncoder.encode(key: key, modifiers: [], text: "", unshifted: nil) ?? []
                let release =
                    keyEncoder.encode(key: key, modifiers: [], text: "", unshifted: nil, action: .release) ?? []
                let stroke = press + release
                return .send(Array(Array(repeating: stroke, count: min(abs(lines), 10)).joined()))
            }

            terminal.scrollViewport(.delta(-lines))
            return .scrolled
        }
        let handled: Bool
        switch wheel {
        case .send(let bytes):
            if !bytes.isEmpty { try? session.send(bytes) }
            handled = true
        case .scrolled:
            handled = false
        }
        if !handled { viewportMoved() }
    }

    /// An event's location in raw surface pixels.
    ///
    /// Just points to device pixels: padding and cell size are the encoder's
    /// business, and it is given the magnified geometry so this needs no
    /// further conversion.
    private func surfacePosition(of event: NSEvent) -> CGPoint {
        let local = convert(event.locationInWindow, from: nil)
        return CGPoint(x: local.x * backingScale, y: local.y * backingScale)
    }

    /// Hands the mouse encoder the geometry it converts positions against.
    private func syncMouseGeometry() {
        let cell = renderer.scaledCellSize
        mouseEncoder.setSurfaceGeometry(
            screenWidth: Int(surfaceSizeInPixels.width),
            screenHeight: Int(surfaceSizeInPixels.height),
            cellWidth: cell.width,
            cellHeight: cell.height,
            padding: renderer.options.padding
        )
    }

    /// Sends a mouse event to the program, and reports whether it took it.
    ///
    /// Shift overrides tracking, which is the long-standing convention for
    /// selecting text inside a program that has grabbed the mouse.
    @discardableResult
    private func sendMouse(
        _ event: NSEvent,
        action: MouseEncoder.Action,
        button: MouseEncoder.Button?
    ) -> Bool {
        guard !event.modifierFlags.contains(.shift) else { return false }
        let bytes: [UInt8]? = session.withTerminal { terminal in
            guard terminal.isMouseTrackingEnabled else { return nil }
            mouseEncoder.sync(with: terminal)
            syncMouseGeometry()
            return mouseEncoder.encode(
                action: action,
                button: button,
                position: surfacePosition(of: event),
                modifiers: event.modifierFlags
            )
        }
        guard let bytes, !bytes.isEmpty else { return false }
        try? session.send(bytes)
        return true
    }
}
