import AppKit
import Foundation
import TTYPty
import TTYRender
import TTYSession
import TTYTheme
import TTYVT
import Testing

@testable import TTYApp

/// The pane's frame loop sleeps when there is nothing to draw, and a wake-up
/// it misses is a frozen pane. One test per reason to wake.

// MARK: - The decision

@Suite struct FrameDemandTests {
    @Test func outputIsOneShot() {
        let demand = FrameDemand()
        #expect(!demand.takeOutput())
        _ = demand.noteOutput()
        #expect(demand.takeOutput())
        #expect(!demand.takeOutput(), "taking should clear it")
        _ = demand.noteOutput()
        _ = demand.noteOutput()
        #expect(demand.takeOutput(), "repeated output coalesces into one frame")
        #expect(!demand.takeOutput())
    }

    @Test func onlyOutputThatFindsTheLoopAsleepWakesIt() {
        let demand = FrameDemand()
        #expect(!demand.noteOutput(), "awake: its next tick finds the output")
        _ = demand.takeOutput()
        #expect(demand.sleep())
        #expect(demand.noteOutput())
        #expect(!demand.noteOutput(), "one wake-up is enough for a burst")
    }

    @Test func theLoopStaysUpForOutputItHasNotSeen() {
        let demand = FrameDemand()
        _ = demand.noteOutput()
        #expect(!demand.sleep())
        #expect(demand.takeOutput())
        #expect(demand.sleep())
    }

    /// Output on one thread and a loop going to sleep on another, as in the
    /// app: whatever the interleaving, the last output is drawn.
    @Test func outputRacingTheLoopToSleepIsNeverLost() {
        let demand = FrameDemand()
        let woken = DispatchSemaphore(value: 0)
        let printed = Counter()
        let writes = 200_000
        Thread.detachNewThread {
            for _ in 0..<writes {
                printed.increment()
                if demand.noteOutput() { woken.signal() }
            }
        }
        var drawn = 0
        while drawn < writes {
            if demand.takeOutput() {
                drawn = printed.value
            } else if demand.sleep(), woken.wait(timeout: .now() + 10) == .timedOut {
                Issue.record("asleep with \(printed.value - drawn) writes undrawn")
                return
            }
        }
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}

// MARK: - The view

/// A window that is never shown: its display link does not fire, so a test's
/// own ticks are the only ones.
@MainActor
private func offscreenWindow() -> NSWindow {
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 500, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    return window
}

@MainActor
@Suite struct FrameLoopTests {
    private let window = offscreenWindow()

    private func makeView(
        script: String = "read line; printf hello; sleep 30", options: TerminalRenderer.Options = .init()
    ) throws -> TerminalView {
        let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13, pixel: .off), displayScale: 2)
        let session = try TerminalSession(
            .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", script]),
            size: PtySize(columns: 40, rows: 8))
        let view = try TerminalView(session: session, glyphs: glyphs, options: options)
        window.contentView?.addSubview(view)
        return view
    }

    /// Pumps the run loop until `condition` holds. The run loop alone: these
    /// tests run inside a main-queue block, so nothing queued there arrives,
    /// which is how a modal alert opened from one leaves the app too.
    private func pump(
        _ mode: RunLoop.Mode = .default, upTo timeout: TimeInterval = 5, until condition: () -> Bool
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return false }
            RunLoop.main.run(mode: mode, before: Date().addingTimeInterval(0.01))
        }
        return true
    }

    /// Ticks as a display would until the loop goes to sleep for good: a
    /// fading glow has it sleep between frames.
    private func settle(_ view: TerminalView, upTo timeout: TimeInterval = 5) -> Bool {
        pump(upTo: timeout) {
            if !view.isFrameLoopAsleep { view.tick() }
            return view.isFrameLoopAsleep && !view.isGlowFading
        }
    }

    @Test func aQuietPaneSleeps() throws {
        let view = try makeView()
        defer { view.session.terminate() }
        #expect(!view.isFrameLoopAsleep, "a new pane has its first frame to draw")
        #expect(settle(view))
        #expect(!pump(upTo: 0.3) { !view.isFrameLoopAsleep }, "nothing happened, so nothing wakes it")
    }

    @Test(arguments: [RunLoop.Mode.default, .modalPanel, .eventTracking])
    func outputWakesIt(in mode: RunLoop.Mode) throws {
        // AppKit adds these two to the common modes as the app launches.
        _ = NSApplication.shared
        CFRunLoopAddCommonMode(CFRunLoopGetMain(), CFRunLoopMode(mode.rawValue as CFString))
        let view = try makeView()
        defer { view.session.terminate() }
        #expect(settle(view))
        try view.session.send("\n")
        #expect(pump(mode) { !view.isFrameLoopAsleep })
        #expect(settle(view), "and it sleeps again once that is drawn")
    }

    @Test func anythingThatAsksForARedrawWakesIt() throws {
        let view = try makeView()
        defer { view.session.terminate() }
        func wakes(_ what: Comment, _ body: () throws -> Void) rethrows {
            #expect(settle(view), what)
            try body()
            #expect(!view.isFrameLoopAsleep, what)
        }
        wakes("a redraw asked for") { view.needsRedraw = true }
        wakes("a selection") { view.selectAll() }
        wakes("a resize") { view.setFrameSize(NSSize(width: 300, height: 200)) }
        wakes("a theme") { view.apply(.defaults) }
        wakes("a search") { view.find("hello") }
        wakes("the end of a search") { view.closeFind(nil) }
        try wakes("scrolling back") {
            let event = try #require(
                CGEvent(
                    scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 3, wheel2: 0, wheel3: 0))
            view.scrollWheel(with: try #require(NSEvent(cgEvent: event)))
        }
    }

    private var glowing: TerminalRenderer.Options {
        var options = TerminalRenderer.Options()
        options.effectsEnabled = true
        options.glowStrength = 1
        options.glowDecay = 14  // gone in 0.4 s
        return options
    }

    @Test func aFadingGlowIsDrawnUntilItHasFaded() throws {
        let view = try makeView(options: glowing)
        defer { view.session.terminate() }
        #expect(settle(view))
        try view.session.send("\n")
        #expect(pump { !view.isFrameLoopAsleep })
        view.tick()
        let drawn = Date()
        #expect(settle(view))
        #expect(Date().timeIntervalSince(drawn) > 0.35, "it went to sleep with the glow still fading")
        let frames = view.framesDrawn
        #expect(!pump(upTo: 0.2) { !view.isFrameLoopAsleep }, "nothing is left to fade")
        #expect(view.framesDrawn == frames)
    }

    /// Thirty frames a second rather than one a beat, asleep between them.
    @Test func aFadingGlowIsDrawnAtItsOwnPace() throws {
        let view = try makeView(options: glowing)
        defer { view.session.terminate() }
        #expect(settle(view))
        try view.session.send("\n")
        #expect(pump { !view.isFrameLoopAsleep })
        view.tick()
        #expect(view.isGlowFading)
        let frames = view.framesDrawn
        var naps = 0
        let faded = pump {
            // A display faster than any there is, to press on the pace.
            for _ in 0..<4 where !view.isFrameLoopAsleep { view.tick() }
            if view.isFrameLoopAsleep, view.isGlowFading { naps += 1 }
            return view.isFrameLoopAsleep && !view.isGlowFading
        }
        #expect(faded)
        // 0.4 s at no less than 28 ms apart, and the one that ends it. A
        // busy machine draws fewer, never more.
        #expect((2...16).contains(view.framesDrawn - frames))
        #expect(naps > 0, "it stayed up between frames of the fade")
    }

    /// The pace is the fade's alone: whatever else wants a frame has the
    /// next beat, however recent the last frame.
    @Test func nothingElseWaitsForTheGlowsPace() throws {
        let view = try makeView(script: "sleep 30", options: glowing)
        defer { view.session.terminate() }
        #expect(settle(view))

        // The tty echoes what is sent. The run loop is not pumped, so the
        // glow's own timer cannot be what draws it.
        func drawEcho() throws -> TimeInterval {
            let last = ProcessInfo.processInfo.systemUptime
            let frames = view.framesDrawn
            try view.session.send("x")
            while view.framesDrawn == frames, ProcessInfo.processInfo.systemUptime < last + 1 { view.tick() }
            #expect(view.framesDrawn == frames + 1)
            return ProcessInfo.processInfo.systemUptime - last
        }
        _ = try drawEcho()

        // Any later than this, and the glow could have been due a frame
        // itself: a busy machine gets another try.
        let soon = 0.025
        var timely = false
        for _ in 0..<50 where !timely {
            #expect(view.isGlowFading)
            timely = try drawEcho() < soon
        }
        #expect(timely, "output waited for the glow's next frame")

        timely = false
        for _ in 0..<50 where !timely {
            _ = try drawEcho()
            let last = ProcessInfo.processInfo.systemUptime
            let frames = view.framesDrawn
            view.needsRedraw = true
            view.tick()
            timely = view.framesDrawn == frames + 1 && ProcessInfo.processInfo.systemUptime - last < soon
        }
        #expect(timely, "a redraw asked for waited for the glow's next frame")
    }

    @Test func liveParticlesKeepItUp() throws {
        var burst = TerminalRenderer.Options.ParticleEmitter()
        burst.count = 4
        burst.lifetime = 0.4
        burst.variation = 0
        var options = TerminalRenderer.Options()
        options.particles = [.bell: burst]
        let view = try makeView(options: options)
        defer { view.session.terminate() }
        #expect(settle(view))
        view.receive([.bell], visible: true)
        #expect(!view.isFrameLoopAsleep)
        let thrown = Date()
        #expect(settle(view))
        #expect(Date().timeIntervalSince(thrown) > 0.35, "it went to sleep with particles in the air")
    }

    /// A program that crashed holding the screen prints nothing more, so
    /// nothing but the clock can end the hold.
    @Test func aHoldRunningOutWakesIt() throws {
        let view = try makeView(script: "read line; printf 'a\\033[?2026hb'; sleep 30")
        defer { view.session.terminate() }
        #expect(settle(view))
        try view.session.send("\n")
        #expect(pump { view.session.withTerminal { $0.isRenderHeld } })
        let held = Date()
        #expect(pump { !view.isFrameLoopAsleep })
        #expect(settle(view), "a hold is slept through")
        #expect(view.session.withTerminal { $0.isRenderHeld })
        #expect(pump(upTo: 3) { !view.isFrameLoopAsleep })
        #expect(Date().timeIntervalSince(held) > 0.8)
        #expect(settle(view))
        #expect(!view.session.withTerminal { $0.isRenderHeld }, "the program's hold ran out")
    }

    /// A tab in the background keeps its panes, and they print. The link
    /// does not fire while its view is hidden; what matters is that it is
    /// not left paused for when the tab comes back.
    @Test func outputWhileHiddenIsWaitingWhenShown() throws {
        let view = try makeView()
        defer { view.session.terminate() }
        #expect(settle(view))
        view.isHidden = true
        try view.session.send("\n")
        #expect(pump { !view.isFrameLoopAsleep })
        view.isHidden = false
        #expect(!view.isFrameLoopAsleep)
    }

    @Test func movingToAWindowWakesIt() throws {
        let view = try makeView()
        defer { view.session.terminate() }
        #expect(settle(view))
        let other = offscreenWindow()
        other.contentView?.addSubview(view)
        #expect(!view.isFrameLoopAsleep, "straight from one window to another")

        #expect(settle(view))
        view.removeFromSuperview()
        try view.session.send("\n")
        #expect(pump { view.session.outputGeneration > 0 })
        other.contentView?.addSubview(view)
        #expect(!view.isFrameLoopAsleep, "back, with output that came meanwhile")
    }
}
