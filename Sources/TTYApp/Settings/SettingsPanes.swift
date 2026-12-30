import AppKit
import SwiftUI
import TTYAttention
import TTYConfig
import TTYSession
import TTYTheme

// One view per pane of the settings window, in the sidebar's order. A
// setting's description sits under its own label; a section has a footer
// only for what is true of all of it.

struct GeneralPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Reopen windows, tabs and splits", isOn: model.onByDefault(\.restoreSession))
                Toggle("Restore each pane's scrollback", isOn: model.onByDefault(\.restoreScrollback))
                    .disabled(model.settings.restoreSession == false)
                LabeledContent {
                    HStack(spacing: 6) {
                        NumberField(value: model.integer(\.windowWidth, default: 96), range: 20...400, label: "Columns")
                        Text("columns").foregroundStyle(.secondary)
                        NumberField(value: model.integer(\.windowHeight, default: 28), range: 5...200, label: "Rows")
                            .padding(.leading, 6)
                        Text("rows").foregroundStyle(.secondary)
                        Pinned(model: model, keys: ["window-width", "window-height"])
                    }
                } label: {
                    Described("New window size", "Applies the next time Scry starts.")
                }
            }

            Section("Shell") {
                TextField(
                    text: Binding(
                        get: { model.settings.command ?? "" },
                        set: { model.settings.command = $0.isEmpty ? nil : $0 }
                    ), prompt: Text("Your login shell")
                ) {
                    Described("Command", "What a new pane runs, through /bin/sh.")
                }
                Toggle(isOn: model.onByDefault(\.shellIntegration)) {
                    Described(
                        "Shell integration",
                        "Lets zsh and bash report prompts, commands and folders. Your startup files are not changed.")
                }
                ScrollbackPicker(model: model)
            }

            Section("Quick Terminal") {
                LabeledContent {
                    ShortcutField(model: model)
                } label: {
                    Described("Shortcut", "Opens a terminal at the top of the screen, from any app.")
                }
                if let problem = model.hotKeyProblem { Problem(problem) }
            }

            Section("Files and Closing") {
                Picker("Open ⌘-clicked files", selection: model.keyword(\.fileLinks, default: "editor")) {
                    Text("Beside the pane").tag("editor")
                    Text("In their own app").tag("system")
                }
                Toggle("Ask before closing a running program", isOn: model.onByDefault(\.confirmClose))
            }

            if model.updatesItself {
                Section("Updates") {
                    Toggle(
                        isOn: Binding(
                            get: { model.settings.updateChecks ?? false },
                            set: { model.settings.updateChecks = $0 }
                        )
                    ) {
                        Described("Check for updates once a day", "A new version is installed only when you choose to.")
                    }
                }
            }
        }
    }
}

/// How much history a pane keeps, as a few sizes; one the file gives that is
/// none of them is listed too, so the menu never misreports it.
private struct ScrollbackPicker: View {
    @ObservedObject var model: SettingsModel

    static let sizes = [10_000_000, 50_000_000, 200_000_000, 500_000_000, 1_000_000_000]

    var body: some View {
        let chosen = model.integer(\.scrollbackLimitBytes, default: TerminalSession.defaultScrollbackLimit)
        Picker(selection: chosen) {
            ForEach(Set(Self.sizes + [chosen.wrappedValue]).sorted(), id: \.self) { bytes in
                Text(Self.title(bytes)).tag(bytes)
            }
        } label: {
            Described("Scrollback per pane", "50 MB is about 48,000 lines. Applies to new panes.")
        }
    }

    static func title(_ bytes: Int) -> String {
        bytes == 0 ? "None" : Int64(bytes).formatted(.byteCount(style: .decimal))
    }
}

struct AppearancePane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        let theme = model.themeDefaults
        Form {
            Section("Theme") {
                ThemeGallery(model: model)
                HStack {
                    Button("Choose File…") { chooseTheme() }
                    Button("Show Themes Folder") { revealThemesFolder() }
                    Spacer()
                    Pinned(model: model, keys: ["theme"])
                }
                if model.themeAdapts {
                    HStack {
                        Picker("Appearance", selection: $model.appearance) {
                            Text("Dark").tag(AppearanceChoice.dark)
                            Text("Light").tag(AppearanceChoice.light)
                            Text("Match macOS").tag(AppearanceChoice.system)
                        }
                        Pinned(model: model, keys: ["appearance"])
                    }
                }
                HStack {
                    Toggle("Reload the theme when its file is saved", isOn: model.onByDefault(\.themeWatch))
                    Pinned(model: model, keys: ["theme-watch"])
                }
                ForEach(model.themeProblems, id: \.self) { Problem($0) }
            }

            Section("Text") {
                FontPicker(
                    model: model, key: "font-family", value: $model.settings.fontFamily,
                    themeFont: theme?.fontFamily, families: SettingsModel.monospacedFamilies)
                ThemeRow(
                    model: model, key: "font-size", label: "Size", value: $model.settings.fontSize,
                    theme: theme?.fontSize, fallback: 13, format: points
                ) { Stepper("Size", value: $0, in: 6...72, step: 1) }
                ThemeRow(
                    model: model, key: "minimum-contrast", label: "Minimum contrast",
                    value: $model.settings.minimumContrast, theme: theme?.minimumContrast, fallback: 1,
                    format: { String(format: "%.1f : 1", $0) }
                ) { Slider(value: $0, in: 1...21).frame(width: 130).accessibilityLabel("Minimum contrast") }
            }

            Section("Glow") {
                Toggle(isOn: $model.settings.allowsGlow) {
                    Described(
                        "Glow when text changes",
                        "Text that just changed is drawn brighter, then fades. Some themes have no glow.")
                }
                ThemeRow(
                    model: model, key: "recency-glow", label: "Strength",
                    // 0 is the switch above, not a strength.
                    value: Binding(
                        get: { model.settings.allowsGlow ? model.settings.recencyGlow : nil },
                        set: { model.settings.recencyGlow = $0 }),
                    theme: theme?.recencyStrength, fallback: 0.35, format: { String(format: "%.2f", $0) }
                ) { Slider(value: $0, in: 0.05...2).frame(width: 130).accessibilityLabel("Strength") }
                .disabled(!model.settings.allowsGlow)
            }

            Section("Pixel Art") {
                HStack {
                    Picker("Draw text as pixel art", selection: $model.settings.pixelMode) {
                        Text("From theme").tag(String?.none)
                        Text("On").tag(String?.some("threshold"))
                        Text("Off").tag(String?.some("off"))
                    }
                    Pinned(model: model, keys: ["pixel-mode"])
                }
                ThemeRow(
                    model: model, key: "pixel-scale", label: "Pixel size",
                    value: Binding(
                        get: { model.settings.pixelScale.map(Double.init) },
                        set: { model.settings.pixelScale = $0.map { Int($0.rounded()) } }),
                    theme: theme.map { Double($0.pixel.scale) }, fallback: 2, format: { "\(Int($0)) px" }
                ) { Stepper("Pixel size", value: $0, in: 1...8, step: 1) }
                LabeledContent {
                    HStack {
                        Text(model.settings.bitmapFont.map { ($0 as NSString).lastPathComponent } ?? "None")
                            .foregroundStyle(.secondary)
                        if model.settings.bitmapFont != nil {
                            Button("Clear") { model.settings.bitmapFont = nil }
                        }
                        Button("Choose…") { chooseBitmapFont() }
                        Pinned(model: model, keys: ["bitmap-font"])
                    }
                } label: {
                    Described("Bitmap font", "A .bdf file, used instead of the font above.")
                }
            }

            Section("Sprites (Experimental)") {
                Toggle(isOn: model.offByDefault(\.sprites)) {
                    Described(
                        "Show the theme's sprites", "Animated characters that show what each pane and tab is doing.")
                }
                ThemeRow(
                    model: model, key: "sprite-scale", label: "Size", value: $model.settings.spriteScale,
                    theme: nil, fallback: 1, format: { String(format: "%g×", $0) }
                ) { Stepper("Size", value: $0, in: 0.5...4, step: 0.5) }
                .disabled(model.settings.sprites != true)
            }
        }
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

struct WindowPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        let tabs = model.themeDefaults?.tabs
        Form {
            Section("Tabs") {
                HStack {
                    Picker(selection: $model.settings.tabBarPosition) {
                        Text("From theme").tag(String?.none)
                        Text("Left side").tag(String?.some("left"))
                        Text("Top").tag(String?.some("top"))
                        Text("Bottom").tag(String?.some("bottom"))
                    } label: {
                        Described("Position", "Down the left side, a tab can expand to list its panes and agents.")
                    }
                    Pinned(model: model, keys: ["tab-bar-position"])
                }
                Toggle(isOn: model.onByDefault(\.tabLight)) {
                    Described("Light tabs by agent state", "Working, waiting for you, finished, failed or at rest.")
                }
                Picker("Agent marks", selection: model.keyword(\.agentMarks, default: "emblems")) {
                    Text("Pixel creatures").tag("emblems")
                    Text("Coloured squares").tag("squares")
                }
                Picker(selection: model.keyword(\.tabTrail, default: "expanded")) {
                    Text("In expanded tabs").tag("expanded")
                    Text("In every sidebar tab").tag("always")
                    Text("Off").tag("off")
                } label: {
                    Described("Agent's last 20 minutes", "A bar for each minute, as tall as the time it worked.")
                }
                FontPicker(
                    model: model, key: "tab-font-family", value: $model.settings.tabFontFamily,
                    themeFont: tabs?.fontFamily, families: SettingsModel.allFamilies)
                ThemeRow(
                    model: model, key: "tab-font-size", label: "Title size", value: $model.settings.tabFontSize,
                    theme: tabs?.fontSize, fallback: 12, format: points
                ) { Stepper("Title size", value: $0, in: 6...36, step: 1) }
                ThemeRow(
                    model: model, key: "tab-detail-font-size", label: "Detail size",
                    value: $model.settings.tabDetailFontSize, theme: tabs?.details[.directory]?.fontSize,
                    fallback: 11, format: points
                ) { Stepper("Detail size", value: $0, in: 6...36, step: 1) }
                Toggle(isOn: model.offByDefault(\.tabFolder)) {
                    Described("Show each tab's folder", "After the tab's name, when the tabs are down the side.")
                }
            }

            SymbolsSection(model: model)

            Section("Folder") {
                Picker(selection: model.keyword(\.directoryBar, default: "top")) {
                    Text("Above each pane").tag("top")
                    Text("Below each pane").tag("bottom")
                    Text("Off").tag("off")
                } label: {
                    Described(
                        "Directory bar",
                        "Shows a pane's folder and git branch. Click a folder to open it in the Finder.")
                }
                Toggle(isOn: model.offByDefault(\.windowDirectory)) {
                    Described(
                        "Show the folder in the title bar",
                        "Drag its icon, or ⌘-click the title for the folders above it.")
                }
            }

            Section("Side Panel") {
                Toggle(isOn: model.onUnless("off", \.ci)) {
                    Described("CI", "Builds of the current branch, read with your gh or glab login.")
                }
                Toggle(isOn: model.onUnless("off", \.ports)) {
                    Described("Running", "What each pane's programs serve and connect to.")
                }
                Toggle(isOn: model.onUnless("off", \.containers)) {
                    Described("Containers", "From Docker, OrbStack, Colima or Podman.")
                }
            }
        }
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
            Footnote("Choose a set, or click a symbol to use it for one status.")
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

struct AgentsPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("While an Agent Works") {
                Toggle(isOn: model.onByDefault(\.desktopNotifications)) {
                    Described(
                        "Desktop notifications", "When an agent or program in another pane finishes or needs you.")
                }
                Toggle(isOn: model.onUnless("manual", \.changesPanel)) {
                    Described("Open the changes panel automatically", "Shows which files an agent is editing.")
                }
                Toggle(isOn: model.onByDefault(\.recaps)) {
                    Described("Recaps", "A summary of what an agent did while you were away.")
                }
            }

            Section("After Reopening Scry") {
                Picker(selection: model.keyword(\.resumeAgents, default: "type")) {
                    Text("Type the resume command").tag("type")
                    Text("Resume automatically").tag("run")
                    Text("Do nothing").tag("off")
                } label: {
                    Described("Agents in reopened panes", "Typed commands wait for you to press Return.")
                }
                .disabled(model.settings.restoreSession == false)
            }

            Section("Scheduled Jobs (Experimental)") {
                Toggle(isOn: model.offByDefault(\.scheduledJobs)) {
                    Described(
                        "Run agents on a schedule", "Each run opens in its own tab. While this is off, no job runs.")
                }
            }
        }
    }
}

/// What other programs can read or do: the keyboard, the control command,
/// and what a companion pane keeps from the agents that read it.
struct PrivacyPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("Access") {
                Toggle(isOn: model.onByDefault(\.secureKeyboardEntry)) {
                    Described("Secure keyboard entry", "Other apps cannot read what you type at a password prompt.")
                }
                Picker(selection: model.keyword(\.control, default: "panes")) {
                    Text("Programs in Scry's panes").tag("panes")
                    Text("Any of your programs").tag("all")
                    Text("Nothing").tag("off")
                } label: {
                    Described(
                        "Allow scry-ctl from",
                        "scry-ctl opens panes and types into them. Applies the next time Scry starts.")
                }
            }

            Section("Companion Panes") {
                Text(
                    "Agents in the same tab can read a companion pane but cannot type into it. Panes › New Companion "
                        + "Pane opens one. A command typed with a leading space is never shared. Tokens, keys and "
                        + "passwords are hidden in everything else."
                )
                .font(.callout).foregroundStyle(.secondary)
            }
            CompanionRuleSection(
                model: model, list: .commands, title: "Private Commands", placeholder: "terraform output",
                footer: "Agents see only the program's name and exit code. A rule matches the start of a command, "
                    + "and `*` matches any text: `gh auth token` also covers `gh auth token --hostname x`.")
            CompanionRuleSection(
                model: model, list: .files, title: "Private Files", placeholder: "*.tfvars",
                footer: "Any command that names one of these files is private. A rule matches a file's name or the "
                    + "end of its path: `.aws/*` covers `~/.aws/credentials`.")
        }
    }
}

/// One of the two lists: the built-ins the user can turn off, plus rules of
/// their own.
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
                    .help("Remove")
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
            Footnote(footer)
        }
    }

    private func add() {
        model.addCompanionRule(draft, to: list)
        draft = ""
    }
}

struct ConfigFilePane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                Text(model.file.path).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                HStack {
                    Button("Open in Editor") { openInEditor() }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.file]) }
                }
            } header: {
                Text("File")
            } footer: {
                Footnote(
                    "Every setting is a `key = value` line in this file. Edit it here or in an editor: changes apply "
                        + "when they are saved, and comments are kept. Theme rules (`theme-rule`) and the glow's fade "
                        + "speed (`recency-decay`) are set only in the file.")
            }

            Section("Problems") {
                if model.diagnostics.isEmpty {
                    Label("No problems", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                }
                ForEach(model.diagnostics, id: \.description) { Problem($0.description) }
            }

            if !model.pinned.isEmpty {
                Section {
                    Text(model.pinned.sorted().joined(separator: ", "))
                        .font(.system(.body, design: .monospaced))
                } header: {
                    Text("Set on the Command Line")
                } footer: {
                    Footnote("These win over the file until Scry restarts.")
                }
            }
        }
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

private func points(_ size: Double) -> String { String(format: "%g pt", size) }
