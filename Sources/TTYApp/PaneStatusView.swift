import AppKit
import QuartzCore
import TTYAttention
import TTYTheme

/// A thin strip along a pane's top edge saying what the pane is doing.
///
/// A sweep while a command runs, the fraction when a program reports
/// progress (OSC 9;4), an amber pulse while it waits on the user, and a
/// flash as it finishes: green and gone for a success, red and left faint
/// for a failure, so a glance across a split finds the pane that broke.
///
/// Core Animation runs the sweep and the pulse on the render server: the
/// terminal's frame loop is demand-driven and must not tick for this.
@MainActor
final class PaneStatusView: NSView {
    enum State: Equatable {
        case idle, working
        case progress(Double)
        case waiting, done, failed
    }

    struct Colours {
        var working: NSColor
        var done: NSColor
        var failed: NSColor
        var waiting: NSColor
    }

    static let height: CGFloat = 2

    private(set) var state: State = .idle
    var colours = Colours(working: .systemBlue, done: .systemGreen, failed: .systemRed, waiting: .systemOrange)

    private let bar = CALayer()
    /// When the current run of work began, so a command quicker than a
    /// blink does not flash its success at someone already looking.
    private var workingSince: CFTimeInterval?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        bar.anchorPoint = .zero
        bar.opacity = 0
        layer?.addSublayer(bar)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        apply(state, previous: state, animated: false)
        CATransaction.commit()
    }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Moves to `next`. `noticed` says whether the user is looking at this
    /// pane, which decides if a quick success is worth a flash.
    func show(_ next: State, noticed: Bool) {
        guard next != state else { return }
        let previous = state
        state = next
        switch next {
        case .working, .progress:
            if workingSince == nil { workingSince = CACurrentMediaTime() }
        default:
            break
        }
        // A success the user watched happen in under a second says nothing
        // they do not know; elsewhere, or after a wait, it is news.
        if next == .done, noticed, let since = workingSince, CACurrentMediaTime() - since < 1 {
            workingSince = nil
            state = .idle
            apply(.idle, previous: previous, animated: true)
            return
        }
        if next != .working, !(next.isProgress) { workingSince = nil }
        apply(next, previous: previous, animated: true)
    }

    private func apply(_ state: State, previous: State, animated: Bool) {
        let width = bounds.width
        let height = bounds.height
        bar.removeAllAnimations()
        switch state {
        case .idle:
            if animated, bar.opacity > 0 { fade(to: 0, over: 0.3) } else { bar.opacity = 0 }

        case .working:
            bar.backgroundColor = colours.working.cgColor
            let segment = max(40, width * 0.28)
            bar.frame = CGRect(x: 0, y: 0, width: segment, height: height)
            bar.opacity = 1
            if reduceMotion {
                // Still there, and still saying "busy", without moving.
                bar.frame = CGRect(x: 0, y: 0, width: width, height: height)
                bar.opacity = 0.45
            } else {
                let sweep = CABasicAnimation(keyPath: "position.x")
                sweep.fromValue = -segment
                sweep.toValue = width
                sweep.duration = 1.3
                sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                sweep.repeatCount = .infinity
                bar.add(sweep, forKey: "sweep")
            }

        case .progress(let fraction):
            bar.backgroundColor = colours.working.cgColor
            bar.opacity = 1
            bar.frame = CGRect(x: 0, y: 0, width: width * min(max(fraction, 0), 1), height: height)

        case .waiting:
            bar.backgroundColor = colours.waiting.cgColor
            bar.frame = CGRect(x: 0, y: 0, width: width, height: height)
            bar.opacity = 1
            if !reduceMotion {
                let pulse = CABasicAnimation(keyPath: "opacity")
                pulse.fromValue = 1
                pulse.toValue = 0.25
                pulse.duration = 0.9
                pulse.autoreverses = true
                pulse.repeatCount = .infinity
                bar.add(pulse, forKey: "pulse")
            }

        case .done, .failed:
            let failed = state == .failed
            bar.backgroundColor = (failed ? colours.failed : colours.done).cgColor
            bar.frame = CGRect(x: 0, y: 0, width: width, height: height)
            // A flash only on the way out of work; a pane that merely
            // redraws while already done stays as it was.
            guard animated, previous != .idle || failed else {
                bar.opacity = failed ? 0.35 : 0
                return
            }
            bar.opacity = 1
            fade(to: failed ? 0.35 : 0, over: 1.4, after: 0.6)
        }
    }

    private func fade(to opacity: Float, over duration: CFTimeInterval, after delay: CFTimeInterval = 0) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = bar.opacity
        fade.toValue = opacity
        fade.beginTime = CACurrentMediaTime() + delay
        fade.duration = duration
        fade.fillMode = .backwards
        bar.opacity = opacity
        bar.add(fade, forKey: "fade")
    }
}

extension PaneStatusView.State {
    fileprivate var isProgress: Bool { if case .progress = self { true } else { false } }
}

extension PaneStatusView.State {
    /// What a pane's attention says the strip should show.
    init(_ attention: PaneAttention) {
        switch attention.mood {
        case .idle: self = .idle
        case .waiting: self = .waiting
        case .done: self = .done
        case .failed: self = .failed
        case .working:
            if case .fraction(let done)? = attention.progress { self = .progress(done) } else { self = .working }
        }
    }
}

extension PaneStatusView.Colours {
    /// The theme's own green, red and yellow, and its accent for work, so
    /// the strip belongs to every theme without one saying a word.
    init(_ theme: ResolvedTheme) {
        func colour(_ c: ThemeColor) -> NSColor {
            NSColor(srgbRed: CGFloat(c.red) / 255, green: CGFloat(c.green) / 255, blue: CGFloat(c.blue) / 255, alpha: 1)
        }
        let ansi = theme.ansi
        func slot(_ i: Int, _ fallback: NSColor) -> NSColor { ansi.indices.contains(i) ? colour(ansi[i]) : fallback }
        self.init(
            working: (theme.focusBorderColor ?? theme.cursor).map(colour) ?? slot(12, .systemBlue),
            done: slot(10, .systemGreen),
            failed: slot(9, .systemRed),
            waiting: slot(11, .systemOrange)
        )
    }
}
