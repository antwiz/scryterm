import AppKit
import TTYApp

/// Routes the pane shortcuts, which live on the window rather than the view
/// because they are about the arrangement, not about any one terminal.
@MainActor
final class PaneCommands: NSObject, NSMenuItemValidation {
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

    /// A split beside the focused pane, made the tab's companion.
    @objc func newCompanion(_ sender: Any?) { window?.panes.splitCompanion() }
    /// Makes the focused pane the tab's companion, or a regular pane again.
    @objc func toggleCompanion(_ sender: Any?) {
        guard let panes = window?.panes, let view = panes.focusedView else { return }
        panes.makeCompanion(view.isCompanion ? nil : view)
    }

    /// Moves a section of the side panel to a window of its own, or back.
    @objc func toggleSectionWindow(_ sender: Any?) {
        guard let item = sender as? NSMenuItem, let section = MainMenu.section(of: item) else { return }
        window?.toggleWindow(of: section)
    }
    @objc func separateSections(_ sender: Any?) { window?.separateSections() }
    @objc func putSectionsBack(_ sender: Any?) { window?.putSectionsBack() }
    @objc func movePaneToNewTab(_ sender: Any?) { window?.movePaneToNewTab() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleSectionWindow(_:)):
            guard let section = MainMenu.section(of: item) else { return false }
            item.title =
                window?.hasWindow(of: section) == true
                ? "Return \(section.name) to Panel" : "Open \(section.name) in Window"
            return window?.canSeparateSections == true
        case #selector(separateSections(_:)): return window?.canSeparateSections == true
        case #selector(putSectionsBack(_:)): return window?.hasSectionWindows == true
        case #selector(movePaneToNewTab(_:)): return window?.canMovePane == true
        case #selector(toggleCompanion(_:)): break
        default: return true
        }
        guard let view = window?.panes.focusedView else { return false }
        item.title = view.isCompanion ? "Make Regular Pane" : "Make Companion"
        // A pane running an agent cannot be the companion; it can stop being one.
        return view.isCompanion || view.agentInCompanionIfMade == nil
    }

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
