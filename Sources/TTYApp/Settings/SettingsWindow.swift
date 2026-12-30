import AppKit
import SwiftUI
import TTYAttention
import TTYConfig
import TTYTheme

/// The settings window: one per app, brought forward rather than reopened.
@MainActor
public final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    public let model: SettingsModel

    public init(model: SettingsModel) {
        self.model = model
        // Toolbar tabs, the way macOS settings windows look: each pane is
        // its own SwiftUI form, and the window resizes to the one shown.
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        let panes: [(String, String, AnyView)] = [
            ("Appearance", "paintpalette", AnyView(AppearancePane(model: model))),
            ("Terminal", "terminal", AnyView(TerminalPane(model: model))),
            ("Companion", "lock.shield", AnyView(CompanionPane(model: model))),
            ("Config File", "doc.text", AnyView(ConfigPane(model: model))),
        ]
        for (title, symbol, view) in panes {
            let controller = NSHostingController(rootView: view.frame(width: 620).padding(.vertical, 8))
            controller.title = title
            let item = NSTabViewItem(viewController: controller)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            tabs.addTabViewItem(item)
        }
        self.tabs = tabs
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.toolbarStyle = .preference
        window.setContentSize(NSSize(width: 620, height: 560))
        window.center()
        // Cmd-, again finds this window; closing only hides it.
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
    }

    private let tabs: NSTabViewController

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    public func present() {
        model.refreshThemes()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    public func windowWillClose(_ notification: Notification) {
        model.saveNow()
    }

    /// Shows a pane by its position, for a capture.
    public func select(pane: Int) {
        tabs.selectedTabViewItemIndex = min(max(pane, 0), tabs.tabViewItems.count - 1)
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

// MARK: - Panes

private struct AppearancePane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                ThemeGallery(model: model)
                HStack {
                    Button("Choose File…") { chooseTheme() }
                    Button("Show Themes Folder") { revealThemesFolder() }
                    Spacer()
                    Pinned(model: model, key: "theme")
                }
                if model.themeAdapts {
                    HStack {
                        Picker("Appearance", selection: $model.appearance) {
                            Text("Dark").tag(AppearanceChoice.dark)
                            Text("Light").tag(AppearanceChoice.light)
                            Text("Match macOS").tag(AppearanceChoice.system)
                        }
                        Pinned(model: model, key: "appearance")
                    }
                }
                ForEach(model.themeProblems, id: \.self) { problem in
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
            } header: {
                Text("Theme")
            }

            Section {
                Picker("Font", selection: $model.settings.fontFamily) {
                    Text("The theme's").tag(String?.none)
                    Divider()
                    ForEach(SettingsModel.monospacedFamilies, id: \.self) { family in
                        Text(family).tag(String?.some(family))
                    }
                }
                OverrideRow(
                    model: model, key: "font-size", label: "Size",
                    value: $model.settings.fontSize, fallback: 13
                ) { value in
                    Stepper(value: value, in: 6...72, step: 1) {
                        Text("\(Int(value.wrappedValue)) pt").monospacedDigit()
                    }
                }
            } header: {
                Text("Text")
            }

            Section {
                Picker("Position", selection: $model.settings.tabBarPosition) {
                    Text("The theme's").tag(String?.none)
                    Divider()
                    Text("Left side").tag(String?.some("left"))
                    Text("Top").tag(String?.some("top"))
                    Text("Bottom").tag(String?.some("bottom"))
                }
                Toggle(
                    "Light tabs by what their agent is doing",
                    isOn: Binding(
                        get: { model.settings.tabLight ?? true },
                        set: { model.settings.tabLight = $0 ? nil : false }
                    ))
                Picker(
                    "Mark each agent with",
                    selection: Binding(
                        get: { model.settings.agentMarks ?? "emblems" },
                        set: { model.settings.agentMarks = $0 == "emblems" ? nil : $0 }
                    )
                ) {
                    Text("A pixel creature").tag("emblems")
                    Text("A coloured square").tag("squares")
                }
                Picker(
                    "Agent's last 20 minutes",
                    selection: Binding(
                        get: { model.settings.tabTrail ?? "expanded" },
                        set: { model.settings.tabTrail = $0 == "expanded" ? nil : $0 }
                    )
                ) {
                    Text("In expanded tabs").tag("expanded")
                    Text("In every sidebar tab").tag("always")
                    Text("Off").tag("off")
                }
                Picker("Font", selection: $model.settings.tabFontFamily) {
                    Text("The theme's").tag(String?.none)
                    Divider()
                    ForEach(SettingsModel.allFamilies, id: \.self) { family in
                        Text(family).tag(String?.some(family))
                    }
                }
                OverrideRow(
                    model: model, key: "tab-font-size", label: "Title size",
                    value: $model.settings.tabFontSize, fallback: 12
                ) { value in
                    Stepper(value: value, in: 6...36, step: 1) {
                        Text("\(Int(value.wrappedValue)) pt").monospacedDigit()
                    }
                }
                OverrideRow(
                    model: model, key: "tab-detail-font-size", label: "Detail size",
                    value: $model.settings.tabDetailFontSize, fallback: 11
                ) { value in
                    Stepper(value: value, in: 6...36, step: 1) {
                        Text("\(Int(value.wrappedValue)) pt").monospacedDigit()
                    }
                }
            } header: {
                Text("Tabs")
            } footer: {
                Text(
                    "Tabs on the left can be expanded to show their folder, agents and status. Along the top or bottom, each tab is one line."
                )
                .font(.caption).foregroundStyle(.secondary)
            }

            SymbolsSection(model: model)

            Section {
                OverrideRow(
                    model: model, key: "minimum-contrast", label: "Minimum contrast",
                    value: $model.settings.minimumContrast, fallback: 1
                ) { value in
                    Slider(value: value, in: 1...21) {
                        Text(String(format: "%.1f : 1", value.wrappedValue)).monospacedDigit()
                    }
                }
                OverrideRow(
                    model: model, key: "recency-glow", label: "Recency glow",
                    value: $model.settings.recencyGlow, fallback: 0
                ) { value in
                    Slider(value: value, in: 0...2) {
                        Text(String(format: "%.2f", value.wrappedValue)).monospacedDigit()
                    }
                }
            } header: {
                Text("Effects")
            } footer: {
                Text("Unticked, the theme decides.").font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Picker("Grid", selection: $model.settings.pixelMode) {
                    Text("The theme's").tag(String?.none)
                    Text("Smooth").tag(String?.some("off"))
                    Text("Pixelized").tag(String?.some("threshold"))
                }
                OverrideRow(
                    model: model, key: "pixel-scale", label: "Art pixel size",
                    value: Binding(
                        get: { model.settings.pixelScale.map(Double.init) },
                        set: { model.settings.pixelScale = $0.map { Int($0.rounded()) } }
                    ), fallback: 2
                ) { value in
                    Stepper(value: value, in: 1...8, step: 1) {
                        Text("\(Int(value.wrappedValue)) px").monospacedDigit()
                    }
                }
                HStack {
                    Text("Bitmap font")
                    Spacer()
                    Text(model.settings.bitmapFont.map { ($0 as NSString).lastPathComponent } ?? "None")
                        .foregroundStyle(.secondary)
                    Button("Choose…") { chooseBitmapFont() }
                    if model.settings.bitmapFont != nil {
                        Button("Clear") { model.settings.bitmapFont = nil }
                    }
                }
            } header: {
                Text("Pixel Art")
            }

            Section {
                Toggle(
                    "Draw the theme's sprites",
                    isOn: Binding(
                        get: { model.settings.sprites ?? false },
                        set: { model.settings.sprites = $0 ? true : nil }
                    ))
                OverrideRow(
                    model: model, key: "sprite-scale", label: "Sprite size",
                    value: $model.settings.spriteScale, fallback: 1
                ) { value in
                    Stepper(value: value, in: 0.5...4, step: 0.5) {
                        Text(String(format: "%g×", value.wrappedValue)).monospacedDigit()
                    }
                }
                .disabled(model.settings.sprites != true)
            } header: {
                Text("Experimental")
            } footer: {
                Text(
                    "The creatures that act out what each pane and tab is doing. Set aside for now, "
                        + "and off unless turned on here."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func chooseTheme() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "css")!]
        panel.directoryURL = model.catalog.directories.first
        if panel.runModal() == .OK, let url = panel.url { model.choose(themeAt: url.path) }
    }

    private func chooseBitmapFont() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "bdf")!]
        if panel.runModal() == .OK, let url = panel.url { model.settings.bitmapFont = url.path }
    }

    private func revealThemesFolder() {
        guard let folder = model.catalog.directories.first else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }
}

/// The status symbols, as onboarding offers them.
private struct SymbolsSection: View {
    @ObservedObject var model: SettingsModel
    @State private var themeIcons: ThemeIcons?

    var body: some View {
        Section {
            SymbolTable(
                choice: model.settings.symbolChoice,
                sets: SymbolTable.sets(for: model.settings.symbolChoice, themeIcons: themeIcons),
                look: .init(
                    ink: .primary, accent: .accentColor, fill: .primary.opacity(0.03),
                    selectedFill: .accentColor.opacity(0.14)),
                themeIcons: themeIcons, colour: colour
            ) { model.settings.symbolChoice = $0 }
            .padding(.vertical, 4)
        } header: {
            Text("Status Symbols")
        } footer: {
            Text("Choose a set, or click a symbol to use it for one status.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .task(id: model.selectedTheme) {
            let path = model.selectedTheme ?? model.catalog.resolve("scry")
            themeIcons = path.flatMap { try? Cascade.load(contentsOf: $0) }.flatMap { ThemeIcons(ResolvedTheme($0)) }
        }
    }

    private func colour(_ status: StatusSymbols.Status) -> Color {
        switch status {
        case .working: .accentColor
        case .waiting: .orange
        case .finished: .green
        case .failed: .red
        }
    }
}

private struct TerminalPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField(
                        "Command",
                        text: Binding(
                            get: { model.settings.command ?? "" },
                            set: { model.settings.command = $0.isEmpty ? nil : $0 }
                        ), prompt: Text("Your login shell"))
                    Pinned(model: model, key: "command")
                }
            } header: {
                Text("New Panes")
            } footer: {
                Text("Run through /bin/sh. Applies to panes opened from now on.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                OverrideRow(
                    model: model, key: "window-width", label: "Columns",
                    value: integer(\.windowWidth), fallback: 96
                ) { value in
                    Stepper(value: value, in: 20...400, step: 1) {
                        Text("\(Int(value.wrappedValue))").monospacedDigit()
                    }
                }
                OverrideRow(
                    model: model, key: "window-height", label: "Rows",
                    value: integer(\.windowHeight), fallback: 28
                ) { value in
                    Stepper(value: value, in: 5...200, step: 1) {
                        Text("\(Int(value.wrappedValue))").monospacedDigit()
                    }
                }
            } header: {
                Text("New Windows")
            } footer: {
                Text("The size a window opens at. Applies the next time Scry starts.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Reload the theme when it is saved", isOn: onByDefault(\.themeWatch))
            } header: {
                Text("Themes")
            }

            Section {
                Toggle("Load shell integration into zsh and bash", isOn: onByDefault(\.shellIntegration))
                Toggle("Ask before closing a running program", isOn: onByDefault(\.confirmClose))
                Toggle("Notify when a pane in the background needs you", isOn: onByDefault(\.desktopNotifications))
                Toggle("Reopen windows, tabs and splits after quitting", isOn: onByDefault(\.restoreSession))
                Toggle("Keep each pane's scrollback too", isOn: onByDefault(\.restoreScrollback))
                    .disabled(model.settings.restoreSession == false)
                Picker(
                    "Agents in reopened panes",
                    selection: Binding(
                        get: { model.settings.resumeAgents ?? "type" },
                        set: { model.settings.resumeAgents = $0 == "type" ? nil : $0 }
                    )
                ) {
                    Text("Type the resume command").tag("type")
                    Text("Resume by themselves").tag("run")
                    Text("Do nothing").tag("off")
                }
                .disabled(model.settings.restoreSession == false)
                TextField(
                    "Quick terminal hotkey",
                    text: Binding(
                        get: { model.settings.quickTerminalHotKey ?? "" },
                        set: { model.settings.quickTerminalHotKey = $0.isEmpty ? nil : $0 }
                    ), prompt: Text("none, or e.g. ctrl+grave"))
                if let problem = model.hotKeyProblem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
                Toggle(
                    "Show changes while an agent runs",
                    isOn: Binding(
                        get: { model.settings.changesPanel != "manual" },
                        set: { model.settings.changesPanel = $0 ? nil : "manual" }
                    ))
            } header: {
                Text("Behaviour")
            }

            Section {
                // Written only when it differs from the default, like the
                // toggles, so a later change of default reaches a file that
                // never chose.
                Picker(
                    "Directory bar",
                    selection: Binding(
                        get: { model.settings.directoryBar ?? "top" },
                        set: { model.settings.directoryBar = $0 == "top" ? nil : $0 }
                    )
                ) {
                    Text("Above each pane").tag("top")
                    Text("Below each pane").tag("bottom")
                    Text("Off").tag("off")
                }
                Toggle(
                    "Show the folder in the title bar",
                    isOn: Binding(
                        get: { model.settings.windowDirectory ?? false },
                        set: { model.settings.windowDirectory = $0 ? true : nil }
                    ))
            } header: {
                Text("Where a Pane Is")
            } footer: {
                Text(
                    "Where each pane is: its folders, which open in the Finder, and its git branch; "
                        + "and the focused pane's folder as a title-bar icon you can drag or Command-click."
                )
                .font(.caption).foregroundStyle(.secondary)
            }

            if model.updatesItself {
                Section {
                    Toggle(
                        "Check for updates automatically",
                        isOn: Binding(
                            get: { model.settings.updateChecks ?? false },
                            set: { model.settings.updateChecks = $0 }
                        ))
                } header: {
                    Text("Updates")
                } footer: {
                    Text("Once a day. A new version is installed only when you choose to.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section {
                Toggle(
                    "Scheduled jobs",
                    isOn: Binding(
                        get: { model.settings.scheduledJobs ?? false },
                        set: { model.settings.scheduledJobs = $0 ? true : nil }
                    ))
            } header: {
                Text("Experimental")
            } footer: {
                Text(
                    "Run a coding agent on a schedule, each run in a tab of its own. "
                        + "While this is off, no job is shown and none runs."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    /// A setting that is on unless the file says otherwise, and is written
    /// only when turned off, so a default the app later changes reaches a
    /// file that never chose.
    private func onByDefault(_ path: WritableKeyPath<TTYConfig.Settings, Bool?>) -> Binding<Bool> {
        Binding(
            get: { model.settings[keyPath: path] ?? true },
            set: { model.settings[keyPath: path] = $0 ? nil : false }
        )
    }

    private func integer(_ path: WritableKeyPath<TTYConfig.Settings, Int?>) -> Binding<Double?> {
        Binding(
            get: { model.settings[keyPath: path].map(Double.init) },
            set: { model.settings[keyPath: path] = $0.map { Int($0.rounded()) } }
        )
    }
}

/// What a companion pane keeps from the agents that read it: two lists,
/// each the built-ins the user can turn off plus rules of their own.
private struct CompanionPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                Text(
                    "Panes › New Companion Pane opens a terminal for your own commands. The agents in its tab "
                        + "can read what you run there and what it prints, and cannot type into it. "
                        + "A command typed with a leading space is never shared; tokens, keys and "
                        + "passwords are blanked in everything that is."
                )
                .font(.callout).foregroundStyle(.secondary)
            } header: {
                Text("Companion Panes")
            }
            CompanionRuleSection(
                model: model, list: .commands, title: "Withheld Commands", placeholder: "terraform output",
                footer:
                    "A command matching one of these is shared as its program's name and exit code only. "
                    + "Words with globs, matched from the start of each command: `gh auth token` "
                    + "withholds `gh auth token --hostname x`, not `gh pr list`.")
            CompanionRuleSection(
                model: model, list: .files, title: "Secret Files", placeholder: "*.tfvars",
                footer:
                    "A command naming one of these files is withheld, whatever it runs: `cat`, `source`, "
                    + "`cp`, an editor. A glob, matched against a file's name and each tail of its path, "
                    + "so `.aws/*` names `~/.aws/credentials`.")
        }
        .formStyle(.grouped)
    }
}

private struct CompanionRuleSection: View {
    @ObservedObject var model: SettingsModel
    let list: SettingsModel.CompanionList
    let title: String
    let placeholder: String
    let footer: String
    @State private var draft = ""

    private var builtIns: [String] {
        switch list {
        case .commands: CompanionRules.builtInCommands
        case .files: CompanionRules.builtInFiles
        }
    }

    var body: some View {
        Section {
            ForEach(model.addedCompanionRules(list), id: \.self) { rule in
                HStack {
                    Text(rule).font(.system(.body, design: .monospaced))
                    Spacer()
                    Button {
                        model.removeCompanionRule(rule, from: list)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Share it again")
                }
            }
            HStack {
                TextField("Rule", text: $draft, prompt: Text(placeholder))
                    .labelsHidden()
                    .font(.system(.body, design: .monospaced))
                    .onSubmit(add)
                Button("Add", action: add)
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            DisclosureGroup(
                "Built in: \(builtIns.filter { model.isWithheld($0, in: list) }.count) of \(builtIns.count) on"
            ) {
                ForEach(builtIns, id: \.self) { rule in
                    Toggle(
                        isOn: Binding(
                            get: { model.isWithheld(rule, in: list) },
                            set: { model.setBuiltIn(rule, withheld: $0, in: list) }
                        )
                    ) {
                        Text(rule).font(.system(.body, design: .monospaced))
                    }
                }
            }
        } header: {
            Text(title)
        } footer: {
            // A key, so the backticks in it set code in monospace.
            Text(LocalizedStringKey(footer)).font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func add() {
        model.addCompanionRule(draft, to: list)
        draft = ""
    }
}

private struct ConfigPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                Text(model.file.path).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                HStack {
                    Button("Open in Editor") { openInEditor() }
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.file])
                    }
                }
            } header: {
                Text("File")
            } footer: {
                Text(
                    "Settings live in this file, as `key = value` lines. Edits made "
                        + "here or in an editor apply as soon as they are saved, and comments are kept."
                )
                .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                if model.diagnostics.isEmpty {
                    Label("No problems", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                }
                ForEach(model.diagnostics, id: \.description) { diagnostic in
                    Label(diagnostic.description, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Problems")
            }

            if !model.pinned.isEmpty {
                Section {
                    Text(model.pinned.sorted().joined(separator: ", "))
                        .font(.system(.body, design: .monospaced))
                } header: {
                    Text("Set on the Command Line")
                } footer: {
                    Text("These win over the file until Scry restarts.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    /// The user's default editor for text: the file has no extension, so asking for its own default app finds
    /// nothing useful.
    private func openInEditor() {
        if !FileManager.default.fileExists(atPath: model.file.path) { model.saveNow() }
        let probe = URL(fileURLWithPath: "/tmp/scry.txt")
        if let editor = NSWorkspace.shared.urlForApplication(toOpen: probe) {
            NSWorkspace.shared.open(
                [model.file], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(model.file)
        }
    }
}

// MARK: - Pieces

/// Themes as cards: each one's background, its palette and its type.
private struct ThemeGallery: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                card(title: "Built-in", summary: "No theme: the default colours.", entry: nil)
                ForEach(model.themes) { entry in
                    card(title: entry.title, summary: entry.summary, entry: entry)
                }
            }
        }
        .frame(height: 190)
    }

    private func card(title: String, summary: String?, entry: ThemeCatalog.Entry?) -> some View {
        let selected = model.selectedTheme == entry?.path
        return Button {
            model.choose(themeAt: entry?.path)
        } label: {
            HStack(spacing: 10) {
                Swatch(entry: entry).frame(width: 120, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    if let summary {
                        Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer()
                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
            }
            .padding(6)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(selected ? Color.accentColor.opacity(0.12) : Color.clear))
        }
        .buttonStyle(.plain)
    }
}

/// A theme in miniature: its background, a line of text in its foreground,
/// and its eight normal colours. A theme with a day and a night is shown as
/// both, side by side, with half the colours each.
private struct Swatch: View {
    let entry: ThemeCatalog.Entry?

    var body: some View {
        HStack(spacing: 0) {
            if let entry {
                if let day = entry.day {
                    page(day.background, day.foreground, day.palette, colours: 0..<4)
                    page(entry.background, entry.foreground, entry.palette, colours: 4..<8)
                } else {
                    page(entry.background, entry.foreground, entry.palette, colours: 0..<8)
                }
            } else {
                page(nil, nil, [], colours: 0..<8)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
    }

    private func page(
        _ background: ThemeColor?, _ foreground: ThemeColor?, _ palette: [ThemeColor], colours: Range<Int>
    ) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(background.map(color) ?? .black)
            VStack(alignment: .leading, spacing: 4) {
                Text("$ ls").font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(foreground.map(color) ?? .white)
                HStack(spacing: 2) {
                    ForEach(colours, id: \.self) { index in
                        Rectangle()
                            .fill((palette[safe: index] ?? foreground).map(color) ?? Color(white: Double(index) / 8))
                            .frame(width: 11, height: 9)
                    }
                }
            }
            // Half a swatch is just wide enough for its four colours.
            .padding(.horizontal, colours.count < 8 ? 5 : 6)
            .padding(.vertical, 6)
        }
    }

    private func color(_ color: ThemeColor) -> Color {
        Color(
            .sRGB, red: Double(color.red) / 255, green: Double(color.green) / 255,
            blue: Double(color.blue) / 255)
    }
}

/// A setting the theme decides unless ticked.
private struct OverrideRow<Control: View>: View {
    @ObservedObject var model: SettingsModel
    let key: String
    let label: String
    @Binding var value: Double?
    let fallback: Double
    @ViewBuilder let control: (Binding<Double>) -> Control

    var body: some View {
        HStack {
            Toggle(
                label,
                isOn: Binding(
                    get: { value != nil },
                    set: { value = $0 ? (value ?? fallback) : nil }
                ))
            Spacer()
            if value != nil {
                control(Binding(get: { value ?? fallback }, set: { value = $0 }))
                    .frame(maxWidth: 260)
            }
            Pinned(model: model, key: key)
        }
    }
}

/// A note that the command line has the final say on a setting.
private struct Pinned: View {
    @ObservedObject var model: SettingsModel
    let key: String

    var body: some View {
        if model.pinned.contains(key) {
            Image(systemName: "terminal")
                .foregroundStyle(.secondary)
                .help("Set on the command line, which wins until Scry restarts.")
        }
    }
}

extension Array {
    fileprivate subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
