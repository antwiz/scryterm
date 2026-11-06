import AppKit
import TTYApp

/// Routes the pane shortcuts, which live on the window rather than the view
/// because they are about the arrangement, not about any one terminal.
@MainActor
final class PaneCommands: NSObject {
    static let shared = PaneCommands()

    private var window: TerminalWindow? {
        (NSApp.delegate as? AppDelegate)?.activeWindow
    }

    @objc func splitRight(_ sender: Any?) { window?.splitRight() }
    @objc func splitDown(_ sender: Any?) { window?.splitDown() }
    @objc func closePane(_ sender: Any?) { window?.closeFocusedPane() }
    @objc func focusLeft(_ sender: Any?) { window?.moveFocus(.left) }
    @objc func focusRight(_ sender: Any?) { window?.moveFocus(.right) }
    @objc func focusUp(_ sender: Any?) { window?.moveFocus(.up) }
    @objc func focusDown(_ sender: Any?) { window?.moveFocus(.down) }
    @objc func cycleForward(_ sender: Any?) { window?.cycleFocus() }
    @objc func cycleBack(_ sender: Any?) { window?.cycleFocus(reversed: true) }
    @objc func jumpToAlert(_ sender: Any?) { window?.jumpToLatestAlert() }

    @objc func newTab(_ sender: Any?) { window?.newTab() }
    @objc func closeTab(_ sender: Any?) { window?.closeTab() }
    @objc func nextTab(_ sender: Any?) { window?.nextTab() }
    @objc func previousTab(_ sender: Any?) { window?.previousTab() }
    @objc func selectTab(_ sender: Any?) {
        // The ordinal is carried on the menu item rather than in nine
        // selectors, so Cmd-1 through Cmd-9 are one code path.
        guard let item = sender as? NSMenuItem else { return }
        window?.selectTab(ordinal: item.tag)
    }
}
