import Foundation

/// Getting ttyerminal's shell integration into a shell without touching the
/// user's own startup files.
///
/// The integration is what makes a shell say where its prompts, commands and
/// output begin (OSC 133) and which directory it is in (OSC 7). Each shell
/// needs its own way in: zsh reads its first startup file from `$ZDOTDIR`, so
/// pointing that at the shipped folder runs a `.zshenv` that puts `ZDOTDIR`
/// back, runs the user's own, and loads the integration. Shells there is no
/// such way into are left as they were.
public enum ShellIntegration {
    /// `configuration` set up to load the integration from `resources`, the
    /// shipped `shell-integration` folder.
    public static func apply(
        to configuration: PtyProcess.Configuration,
        resources: URL,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> PtyProcess.Configuration {
        let shell = URL(fileURLWithPath: configuration.executable).lastPathComponent
        guard shell == "zsh" else { return configuration }

        var integrated = configuration
        // The user's own, if they had one, for the .zshenv to put back.
        if let mine = configuration.environment["ZDOTDIR"] ?? environment["ZDOTDIR"] {
            integrated.environment["TTYTERM_ZSH_ZDOTDIR"] = mine
        }
        integrated.environment["ZDOTDIR"] = resources.appendingPathComponent("zsh").path
        return integrated
    }
}
