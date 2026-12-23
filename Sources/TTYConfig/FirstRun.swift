import Foundation

/// Whether this is the first time the app has been opened, for onboarding.
///
/// A marker file, beside the saved session, rather than a config key: the
/// config file is the user's, and "has seen a window" is not a choice they
/// made.
public struct FirstRun: Sendable {
    public let marker: URL

    public init(marker: URL) { self.marker = marker }

    /// `~/Library/Application Support/scry/welcomed`.
    public static func standard() -> FirstRun {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return FirstRun(marker: support.appendingPathComponent("scry/welcomed"))
    }

    /// Answers once: asking leaves the marker, whatever the answer.
    ///
    /// Someone with a config file or a saved session has used the app
    /// already, from before there was a marker, and is not asked to set it
    /// up. They get the marker too, or closing every window -- which forgets
    /// the session -- would make them new again. And it is left before
    /// onboarding shows rather than after, so quitting half way through is
    /// an answer, and a crash there cannot happen at every launch.
    ///
    /// Neither question is asked once there is a marker: finding out about
    /// the session reads it, and this runs at every launch.
    public func claim(hasConfig: @autoclosure () -> Bool, hasSession: @autoclosure () -> Bool) -> Bool {
        let manager = FileManager.default
        guard !manager.fileExists(atPath: marker.path) else { return false }
        try? manager.createDirectory(
            at: marker.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        manager.createFile(atPath: marker.path, contents: nil)
        return !hasConfig() && !hasSession()
    }
}
