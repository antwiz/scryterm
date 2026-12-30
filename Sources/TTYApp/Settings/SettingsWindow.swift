import AppKit
import Combine
import SwiftUI
import TTYConfig

/// The panes of the settings window, in the order the sidebar lists them.
enum SettingsPane: Int, CaseIterable, Identifiable {
    case general, appearance, window, agents, privacy, configFile

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .window: "Window"
        case .agents: "Agents"
        case .privacy: "Privacy"
        case .configFile: "Config File"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .window: "macwindow"
        case .agents: "sparkles.rectangle.stack"
        case .privacy: "lock.shield"
        case .configFile: "doc.text"
        }
    }
}

/// Which pane is showing, shared by the sidebar and the pane beside it.
@MainActor
private final class SettingsNavigation: ObservableObject {
    @Published var pane = SettingsPane.general
}

/// The settings window: one per app, brought forward rather than reopened.
@MainActor
public final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    public let model: SettingsModel

    private static let sidebarWidth: CGFloat = 180
    private static let paneWidth: CGFloat = 580

    public init(model: SettingsModel) {
        self.model = model
        let navigation = SettingsNavigation()
        self.navigation = navigation

        let split = NSSplitViewController()
        let sidebar = NSSplitViewItem(
            sidebarWithViewController: Self.fixed(Sidebar(navigation: navigation), width: Self.sidebarWidth))
        sidebar.canCollapse = false
        split.addSplitViewItem(sidebar)
        split.addSplitViewItem(
            NSSplitViewItem(
                viewController: Self.fixed(PaneView(model: model, navigation: navigation), width: Self.paneWidth)))

        let window = NSWindow(contentViewController: split)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        // An empty toolbar is what gives the title bar the height and the
        // split that a window with a sidebar has.
        window.toolbar = NSToolbar(identifier: "settings")
        window.toolbarStyle = .unified
        window.title = navigation.pane.title
        // Only the height is worth changing: the forms are one column.
        let width = Self.sidebarWidth + Self.paneWidth + split.splitView.dividerThickness
        window.contentMinSize = NSSize(width: width, height: 420)
        window.contentMaxSize = NSSize(width: width, height: 10_000)
        window.setContentSize(NSSize(width: width, height: 640))
        window.center()
        // Cmd-, again finds this window; closing only hides it.
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        titled = navigation.$pane.sink { [weak window] pane in window?.title = pane.title }
    }

    private let navigation: SettingsNavigation
    private var titled: AnyCancellable?

    private static func fixed(_ view: some View, width: CGFloat) -> NSViewController {
        let controller = NSHostingController(rootView: view.frame(width: width))
        // The window decides the height; a hosting controller left to size
        // itself makes it as tall as the longest pane.
        controller.sizingOptions = []
        controller.view.widthAnchor.constraint(equalToConstant: width).isActive = true
        return controller
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    public func present() {
        model.refreshThemes()
        model.isShown = true
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    public func windowWillClose(_ notification: Notification) {
        model.isShown = false
        model.saveNow()
    }

    /// Shows a pane by its position, for a capture.
    public func select(pane: Int) {
        navigation.pane = SettingsPane(rawValue: min(max(pane, 0), SettingsPane.allCases.count - 1)) ?? .general
    }

    /// Draws the window's content to a PNG, the way `capturePNG` does for a
    /// terminal window: through the views, needing no screen recording.
    public func capturePNG(to path: String) throws {
        guard let view = window?.contentView,
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { throw CocoaError(.fileWriteUnknown) }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: URL(fileURLWithPath: path))
    }
}

private struct Sidebar: View {
    @ObservedObject var navigation: SettingsNavigation

    var body: some View {
        List(
            SettingsPane.allCases,
            selection: Binding<SettingsPane.ID?>(
                get: { navigation.pane.id },
                // A click below the last row clears a list's selection; the
                // pane showing is still the one selected.
                set: { id in if let pane = id.flatMap(SettingsPane.init(rawValue:)) { navigation.pane = pane } })
        ) { pane in
            Label(pane.title, systemImage: pane.symbol)
        }
        .listStyle(.sidebar)
    }
}

private struct PaneView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var navigation: SettingsNavigation

    var body: some View {
        // Config File lists it with its other problems.
        let problem = navigation.pane == .configFile ? nil : model.fileProblem
        pane
            .formStyle(.grouped)
            .disabled(problem != nil)
            .safeAreaInset(edge: .top, spacing: 0) {
                if let problem {
                    Problem("Config file: \(problem)")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(.bar)
                }
            }
    }

    private var pane: some View {
        Group {
            switch navigation.pane {
            case .general: GeneralPane(model: model)
            case .appearance: AppearancePane(model: model)
            case .window: WindowPane(model: model)
            case .agents: AgentsPane(model: model)
            case .privacy: PrivacyPane(model: model)
            case .configFile: ConfigFilePane(model: model)
            }
        }
    }
}
