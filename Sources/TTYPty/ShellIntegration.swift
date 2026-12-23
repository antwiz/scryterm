import Foundation

/// Getting Scry's shell integration into a shell without touching the
/// user's own startup files.
///
/// The integration is what makes a shell say where its prompts, commands and
/// output begin (OSC 133) and which directory it is in (OSC 7). Each shell
/// needs its own way in. zsh reads its first startup file from `$ZDOTDIR`, so
/// pointing that at the shipped folder runs a `.zshenv` that puts `ZDOTDIR`
/// back, runs the user's own, and loads the integration. bash takes the name
/// of a startup file on its command line, and the shipped one reads the
/// user's first. Shells there is no such way into are left as they were.
public enum ShellIntegration {
    /// Tells the shipped startup file whose place it takes: a login shell's
    /// files or an interactive one's.
    private static let bashStartup = "SCRY_BASH_STARTUP"

    /// `configuration` set up to load the integration from `resources`, the
    /// shipped `shell-integration` folder.
    public static func apply(
        to configuration: PtyProcess.Configuration,
        resources: URL,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> PtyProcess.Configuration {
        var integrated = configuration
        switch shell(of: configuration) {
        case "zsh":
            // The user's own, if they had one, for the .zshenv to put back.
            if let mine = configuration.environment["ZDOTDIR"] ?? environment["ZDOTDIR"] {
                integrated.environment["SCRY_ZSH_ZDOTDIR"] = mine
            }
            integrated.environment["ZDOTDIR"] = resources.appendingPathComponent("zsh").path
        case "bash":
            // With arguments it was asked for something in particular: a
            // script, a command, a startup file of the caller's.
            guard configuration.arguments.count == 1 else { return configuration }
            // bash ignores --rcfile in a login shell, so it is started as an
            // ordinary one and the file reads what a login shell would.
            let isLogin = configuration.arguments[0].hasPrefix("-")
            integrated.arguments = [
                "bash", "--rcfile", resources.appendingPathComponent("bash/startup.bash").path,
            ]
            integrated.environment[bashStartup] = isLogin ? "login" : "interactive"
        default:
            break
        }
        return integrated
    }

    /// Whether `configuration` starts a shell that will load the integration,
    /// and so say when its line editor reads input.
    public static func isApplied(to configuration: PtyProcess.Configuration) -> Bool {
        switch shell(of: configuration) {
        case "zsh": configuration.environment["ZDOTDIR"] != nil
        case "bash": configuration.environment[bashStartup] != nil
        default: false
        }
    }

    private static func shell(of configuration: PtyProcess.Configuration) -> String {
        URL(fileURLWithPath: configuration.executable).lastPathComponent
    }
}
