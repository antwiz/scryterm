import AppKit
import TTYPty
import TTYTheme

/// Scry in miniature, for onboarding: the tab bar, panes and renderer of a
/// terminal window, on a script instead of a shell.
///
/// The real views rather than a drawing of them, so what a theme or a font
/// does here is what it will do, and the marks in the tabs are the marks.
/// The script is an agent at work and three more tabs, one in each state
/// worth knowing, reporting themselves as any agent's hooks would
/// (OSC 7501).
@MainActor
final class OnboardingPreview: NSView {
    let host: TabbedPaneHost
    private let clip = NSView()

    /// - Parameter makePane: a terminal running a program, from whatever
    ///   the app builds its own panes with.
    init(makePane: @MainActor (PtyProcess.Configuration) throws -> TerminalView) throws {
        struct NoMore: Error {}
        func pane(_ script: String) throws -> TerminalView {
            // At the root of the disk, so nothing that reads a pane's folder
            // finds a repository, or anything about whose Mac this is.
            try makePane(
                .init(
                    executable: "/bin/sh", arguments: ["/bin/sh", "-c", Self.prelude + script], workingDirectory: "/"))
        }
        let first = PaneContainerView(first: try pane(Self.working)) { _ in throw NoMore() }
        host = TabbedPaneHost(first: first) { _ in throw NoMore() }
        host.ciPanel.isEnabled = false
        host.runningPanel.isEnabled = false
        host.containersPanel.isEnabled = false
        for script in [Self.waiting, Self.finished, Self.failed] {
            host.addTab(tree: .leaf(try pane(script)), focusing: 0, select: false)
        }
        host.tabBarWidth = 196
        super.init(frame: .zero)

        wantsLayer = true
        shadow = NSShadow()
        layer?.shadowRadius = 34
        layer?.shadowOffset = CGSize(width: 0, height: -14)
        clip.wantsLayer = true
        clip.layer?.cornerRadius = 11
        clip.layer?.masksToBounds = true
        clip.layer?.borderWidth = 1
        addSubview(clip)
        clip.addSubview(host)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("A preview of Scry with your choices")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    /// A picture to VoiceOver, not a terminal to go into.
    override func accessibilityChildren() -> [Any]? { [] }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        clip.frame = bounds
        host.frame = clip.bounds
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 11, cornerHeight: 11, transform: nil)
    }

    func apply(_ theme: ResolvedTheme, look: OnboardingLook) {
        host.apply(theme)
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = look.isDark ? 0.55 : 0.2
        clip.layer?.borderColor = look.ink.appKit.withAlphaComponent(look.isDark ? 0.14 : 0.12).cgColor
    }

    /// Ends the scripts. They would end with the app, but the window goes
    /// long before that.
    func stop() {
        for view in host.allPanes.flatMap(\.terminalViews) { view.session.terminate() }
    }

    func captureImage(scale: CGFloat) throws -> CGImage? {
        try host.activePanes.map { try host.captureImage(of: $0, scale: scale) }
    }

    // MARK: - The script

    /// Only what every Mac's `/bin/sh` has. That is bash 3.2, which takes the
    /// first byte of a character after `$name` as part of the name: a
    /// variable before anything past ASCII needs its braces.
    private static let prelude = #"""
        r='\033[0m'; b='\033[1m'; d='\033[2m'
        red='\033[31m'; green='\033[32m'; yellow='\033[33m'; purple='\033[35m'; cyan='\033[36m'
        say() { printf "$1\n"; }
        osc() { printf "\033]$1\033\\\\"; }
        did() { say "${purple}●$r $b$1$r $2  $d$3$r"; }
        """# + "\n"

    static let working = #"""
        osc '2;◐ Add rate limiting'
        osc '7501;state=working:app=claude-code'
        while :; do
          printf '\033[H\033[2J\033[3J\033[?25l'
          say "$d>$r Add rate limiting to the API, with tests."
          say ''
          sleep 1
          did Read src/server.ts
          sleep 0.8
          did Edit src/server.ts '+4 -1'
          sleep 0.4
          say "  $d 41$r ${red}- return route(request)$r"
          say "  $d 41$r ${green}+ const key = apiKey(request)$r"
          say "  $d 42$r ${green}+ if (!limits.take(key)) return$r"
          say "  $d 43$r ${green}+   tooMany($yellow\"60 a minute\"$green)$r"
          sleep 1.2
          did Write tests/limiter.test.ts '+48'
          sleep 1
          say ''
          say "  $d\$$r npm test"
          sleep 0.9
          for name in keys links limiter; do say "  ${green}✓$r tests/$name.test.ts"; sleep 0.25; done
          say "  ${b}31 passed$r $d(1.8s)$r"
          say ''
          say "See ${cyan}docs/rate-limits.md$r for the limits."
          sleep 12
        done
        """#

    static let waiting = #"""
        osc '2;Migrate the users table'
        osc '7501;state=blocked:kind=permission:app=claude-code'
        say "${yellow}Run this command?$r"
        while :; do sleep 60; done
        """#

    static let finished = #"""
        osc '2;Fix the flaky test'
        osc '7501;state=working:app=codex'
        sleep 0.2
        osc '7501;state=done:app=codex'
        while :; do sleep 60; done
        """#

    static let failed = #"""
        osc '2;Deploy to staging'
        osc '7501;state=working:app=claude-code'
        sleep 0.2
        osc '7501;state=error:app=claude-code'
        while :; do sleep 60; done
        """#
}
