import AppKit
import Sparkle

/// Scry replacing itself with a newer release, through Sparkle.
///
/// Only a release has a feed and a key in its Info.plist (`release.sh` puts
/// them there), so a checkout's build, a test and a bare executable have no
/// updater at all rather than one that would replace what someone just built.
///
/// Nothing is installed until the user asks for it. Installing quits the app
/// the way ⌘Q does, so a running program and an unsaved file are asked about
/// first, and the session comes back afterwards.
@MainActor
final class AppUpdates: NSObject {
    private let controller: SPUStandardUpdaterController
    private var choice: NSKeyValueObservation?

    /// Whether an Info.plist names both where updates are listed and the key
    /// they must be signed with. One without the other is no updater.
    static func isConfigured(_ info: [String: Any]) -> Bool {
        ["SUFeedURL", "SUPublicEDKey"].allSatisfy { (info[$0] as? String)?.isEmpty == false }
    }

    /// Nil in a build that has no feed.
    ///
    /// - Parameters:
    ///   - automatic: The `update-checks` setting; nil when the file does not
    ///     say, which leaves Sparkle to ask on the second launch.
    ///   - onChoice: Told what the user answers when asked, to go in the file.
    init?(bundle: Bundle, automatic: Bool?, onChoice: @escaping @MainActor (Bool) -> Void) {
        guard Self.isConfigured(bundle.infoDictionary ?? [:]) else { return nil }
        controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        super.init()
        // Before it starts: an updater that has been told does not ask.
        apply(automatic: automatic)
        choice = controller.updater.observe(\.automaticallyChecksForUpdates) { _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                onChoice(self.controller.updater.automaticallyChecksForUpdates)
            }
        }
        controller.startUpdater()
    }

    /// Makes the updater do what the file says. Written only when it differs:
    /// Sparkle keeps any answer it is given, and one it was not given is what
    /// makes it ask.
    func apply(automatic: Bool?) {
        let wanted = automatic ?? false
        if automatic != nil || controller.updater.automaticallyChecksForUpdates {
            controller.updater.automaticallyChecksForUpdates = wanted
        }
    }

    var canCheck: Bool { controller.updater.canCheckForUpdates }

    func check() { controller.checkForUpdates(nil) }
}
