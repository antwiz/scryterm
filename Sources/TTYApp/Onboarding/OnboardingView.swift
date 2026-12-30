import SwiftUI
import TTYConfig
import TTYTheme

/// Onboarding's words and controls, over the pixel field and beside the
/// preview. Drawn in the colours of the theme on screen, so choosing one
/// restyles the question along with the answer.
struct OnboardingView: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject var settings: SettingsModel
    /// Where the controls live once the preview is beside them.
    static let column: CGFloat = 404
    static let margin: CGFloat = 48

    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            if model.step == .welcome {
                WelcomeScreen(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.asymmetric(insertion: moving(from: -30), removal: leaving(to: -30)))
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ZStack(alignment: .topLeading) {
                        screen
                            .id(model.step)
                            .transition(
                                .asymmetric(
                                    insertion: moving(from: model.forward ? 34 : -34),
                                    removal: leaving(to: model.forward ? -34 : 34)))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    if let problem = settings.fileProblem {
                        Text(verbatim: "Config file: \(problem)").font(.system(size: 12))
                            .foregroundStyle(model.look.waiting.swiftUI)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 12)
                    }
                    Footer(model: model)
                }
                .padding(.top, 72)
                .padding(.bottom, 32)
                .frame(width: Self.column)
                .padding(.leading, Self.margin)
                .transition(.asymmetric(insertion: moving(from: 0), removal: leaving(to: 0)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(model.look.ink.swiftUI)
        .tint(model.look.accent.swiftUI)
        .environment(\.colorScheme, model.look.isDark ? .dark : .light)
        .opacity(model.isLeaving ? 0 : 1)
        .animation(reducesMotion ? nil : .spring(duration: 0.5, bounce: 0.12), value: model.step)
        .animation(reducesMotion ? nil : .easeInOut(duration: 0.3), value: model.look)
        .animation(reducesMotion ? nil : .easeIn(duration: 0.18), value: model.isLeaving)
        .ignoresSafeArea()
    }

    private func moving(from offset: CGFloat) -> AnyTransition {
        reducesMotion ? .opacity : .offset(x: offset).combined(with: .opacity)
    }

    /// Out quicker than in: the old words are gone before the new ones, or
    /// the preview, arrive where they were.
    private func leaving(to offset: CGFloat) -> AnyTransition {
        moving(from: offset).animation(reducesMotion ? nil : .easeOut(duration: 0.14))
    }

    @ViewBuilder private var screen: some View {
        switch model.step {
        case .welcome: EmptyView()
        case .theme: ThemeScreen(model: model, settings: settings)
        case .font: FontScreen(model: model, settings: settings)
        case .status: StatusScreen(model: model, settings: settings)
        case .shortcuts: ShortcutsScreen(model: model, settings: settings)
        }
    }
}

// MARK: - Screens

private struct WelcomeScreen: View {
    let model: OnboardingModel

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 132, height: 132)
                .accessibilityHidden(true)
                .arriving(0)
            Text("Welcome to Scry")
                .font(.system(size: 40, weight: .semibold))
                .padding(.top, 22)
                .arriving(1)
            Text("A terminal for working with coding agents.")
                .font(.system(size: 16))
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .opacity(0.72)
                .padding(.top, 12)
                .arriving(2)
            Button("Set up Scry") { model.advance() }
                .buttonStyle(ProminentButton(look: model.look))
                .keyboardShortcut(.defaultAction)
                .padding(.top, 34)
                .arriving(3)
            Button("Skip") { model.finish() }
                .buttonStyle(QuietButton())
                .padding(.top, 14)
                .arriving(4)
        }
        .padding(.bottom, 12)
    }
}

private struct ThemeScreen: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject var settings: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading("Theme", "The preview updates as you choose.")
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14
            ) {
                ForEach(model.themes) { theme in
                    ThemeCard(
                        theme: theme, look: model.look, isSelected: theme.path == model.selectedTheme
                    ) { model.choose(theme) }
                }
            }
            .padding(.top, 26)
            .arriving(2)
            Segments(
                look: model.look, selection: settings.appearance,
                options: [
                    (.dark, "Night", "moon.fill"), (.light, "Day", "sun.max.fill"),
                    (.system, "Match macOS", "circle.lefthalf.filled"),
                ]
            ) { choice in model.change { $0.appearance = choice } }
            .padding(.top, 20)
            .arriving(3)
        }
    }
}

private struct FontScreen: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject var settings: SettingsModel

    private var fonts: [String] { model.offeredFonts(installed: Self.installed) }
    /// Read once: a view's body runs for every click, and the list is the
    /// whole Mac's.
    private static let installed = NSFontManager.shared.availableFontFamilies

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading("Font", "Choose a font and size for the terminal.")
            VStack(spacing: 6) {
                row(nil, title: "Theme default", family: model.themeFont)
                ForEach(fonts, id: \.self) { family in row(family, title: family, family: family) }
            }
            .padding(.top, 24)
            .arriving(2)
            HStack {
                Text("Size").font(.system(size: 13, weight: .medium))
                Spacer()
                SizeControl(look: model.look, size: model.fontSize) { model.setFontSize($0) }
            }
            .padding(.top, 20)
            .arriving(3)
            Text("You can choose any installed font in Settings.")
                .font(.system(size: 12)).opacity(0.6)
                .padding(.top, 14)
                .arriving(4)
        }
    }

    private func row(_ value: String?, title: String, family: String?) -> some View {
        let selected = settings.settings.fontFamily == value
        return Button {
            model.change { $0.settings.fontFamily = value }
        } label: {
            HStack(spacing: 12) {
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer(minLength: 8)
                Text(verbatim: "{ 0O 1lI } =>")
                    .font(family.map { .custom($0, fixedSize: 13) } ?? .system(size: 13, design: .monospaced))
                    .opacity(0.8)
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(Plate(look: model.look, isSelected: selected))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButton())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct StatusScreen: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject var settings: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading("Status symbols", "Choose a set, or click a symbol to use it for one status.")
            SymbolTable(
                choice: model.symbols,
                sets: SymbolTable.sets(for: model.symbols, themeIcons: model.themeIcons),
                look: .init(
                    ink: model.look.ink.swiftUI, accent: model.look.accent.swiftUI,
                    fill: Plate.fill(model.look, isSelected: false),
                    selectedFill: Plate.fill(model.look, isSelected: true)),
                themeIcons: model.themeIcons, colour: colour
            ) { model.symbols = $0 }
            .padding(.top, 18)
            .arriving(2)
            VStack(spacing: 0) {
                toggle(
                    "Desktop notifications", "When an agent in another pane finishes or needs you.",
                    get: { $0.desktopNotifications ?? true }, set: { $0.desktopNotifications = $1 ? nil : false })
                Rule(look: model.look)
                toggle(
                    "Open the changes panel automatically", "Shows which files an agent is editing.",
                    get: { $0.changesPanel != "manual" }, set: { $0.changesPanel = $1 ? nil : "manual" })
                Rule(look: model.look)
                toggle(
                    "Recaps", "A summary of what an agent did while you were away.",
                    get: { $0.recaps ?? true }, set: { $0.recaps = $1 ? nil : false })
            }
            .padding(.horizontal, 14)
            .background(Plate(look: model.look, isSelected: false))
            .padding(.top, 16)
            .arriving(3)
            Text(LocalizedStringKey(note))
                .font(.system(size: 12))
                .lineSpacing(2)
                .opacity(0.65)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
                .arriving(4)
        }
    }

    /// The one thing worth knowing about an agent that is installed: Claude
    /// Code says it is waiting only to a terminal it was told to notify
    /// (`docs/agents.md`), so without that its prompts look like replies.
    private var note: String {
        guard model.agents.contains("Claude Code") else { return "Claude Code, Codex and pi work without any setup." }
        return "To see when Claude Code needs permission, set its notifications to **Terminal Bell** in `/config`."
    }

    private func colour(_ status: StatusSymbols.Status) -> Color {
        switch status {
        case .working: model.look.accent.swiftUI
        case .waiting: model.look.waiting.swiftUI
        case .finished: model.look.finished.swiftUI
        case .failed: model.look.failed.swiftUI
        }
    }

    private func toggle(
        _ title: String, _ detail: String, get: @escaping (TTYConfig.Settings) -> Bool,
        set: @escaping (inout TTYConfig.Settings, Bool) -> Void
    ) -> some View {
        SwitchRow(
            title: title, detail: detail, look: model.look,
            isOn: Binding(
                get: { get(settings.settings) },
                set: { value in model.change { set(&$0.settings, value) } }))
    }
}

private struct ShortcutsScreen: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject var settings: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading("Shortcuts", "The command palette lists every command and its shortcut.")
            VStack(alignment: .leading, spacing: 13) {
                shortcut(["⇧", "⌘", "P"], "Command palette")
                shortcut(["⌘", "T"], "New tab")
                shortcut(["⌘", "D"], "Split pane")
                shortcut(["⌘", "B"], "Show files")
            }
            .padding(.top, 26)
            .arriving(2)
            VStack(alignment: .leading, spacing: 0) {
                SwitchRow(
                    title: "Quick terminal (⌃`)", detail: "Press ⌃` in any app to open a terminal.",
                    look: model.look, isOn: Binding(get: { model.quickTerminal }, set: { model.quickTerminal = $0 }))
                if let problem = settings.hotKeyProblem, model.quickTerminal {
                    Text(problem).font(.system(size: 12)).foregroundStyle(model.look.waiting.swiftUI)
                        .padding(.bottom, 12)
                }
            }
            .padding(.horizontal, 14)
            .background(Plate(look: model.look, isSelected: false))
            .padding(.top, 28)
            .arriving(3)
            Text("You can change these choices in Settings (⌘,).")
                .font(.system(size: 12)).opacity(0.65)
                .padding(.top, 14)
                .arriving(4)
        }
    }

    private func shortcut(_ keys: [String], _ title: String) -> some View {
        HStack(spacing: 16) {
            HStack(spacing: 4) {
                ForEach(keys, id: \.self) { KeyCap(key: $0, look: model.look) }
            }
            .frame(width: 92, alignment: .leading)
            Text(title).font(.system(size: 14))
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Pieces

private struct Heading: View {
    let title: String
    let detail: String

    init(_ title: String, _ detail: String) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 30, weight: .semibold)).arriving(0)
                .accessibilityAddTraits(.isHeader)
            Text(detail).font(.system(size: 14)).lineSpacing(2).opacity(0.72)
                .fixedSize(horizontal: false, vertical: true)
                .arriving(1)
        }
    }
}

/// Back, where you are, and on. The squares are buttons: nothing here has
/// to be done in order.
private struct Footer: View {
    @ObservedObject var model: OnboardingModel

    var body: some View {
        HStack(spacing: 0) {
            Button("Back") { model.back() }
                .buttonStyle(QuietButton())
                .keyboardShortcut(.cancelAction)
            Spacer()
            HStack(spacing: 2) {
                ForEach(OnboardingStep.allCases.dropFirst(), id: \.self) { step in
                    Button {
                        model.go(to: step)
                    } label: {
                        Rectangle()
                            .fill(
                                step == model.step
                                    ? model.look.accent.swiftUI : model.look.ink.swiftUI.opacity(0.25)
                            )
                            .frame(width: step == model.step ? 18 : 6, height: 6)
                            .padding(5)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Step \(step.rawValue) of \(OnboardingStep.allCases.count - 1)")
                    .accessibilityAddTraits(step == model.step ? .isSelected : [])
                }
            }
            Spacer()
            Button(model.step == .shortcuts ? "Open Scry" : "Continue") { model.advance() }
                .buttonStyle(ProminentButton(look: model.look))
                .keyboardShortcut(.defaultAction)
        }
    }
}

/// A theme as a small window in its own colours, on the half being shown.
private struct ThemeCard: View {
    let theme: ThemeCatalog.Entry
    let look: OnboardingLook
    let isSelected: Bool
    let choose: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 8) {
                miniature
                    .frame(height: 92)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7).strokeBorder(look.ink.swiftUI.opacity(isHovered ? 0.4 : 0.16))
                    )
                    .padding(4)
                    .overlay(
                        RoundedRectangle(cornerRadius: 11)
                            .strokeBorder(isSelected ? look.accent.swiftUI : .clear, lineWidth: 2))
                Text(theme.title).font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                    .padding(.leading, 5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButton())
        .onHover { isHovered = $0 }
        .accessibilityLabel(theme.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var miniature: some View {
        let day = look.isDark ? nil : theme.day
        let page = day?.background ?? theme.background
        let ink = day?.foreground ?? theme.foreground
        let palette = day?.palette ?? theme.palette
        func colour(_ index: Int) -> Color { (palette.indices.contains(index) ? palette[index] : ink).swiftUI }
        func bar(_ width: CGFloat, _ colour: Color) -> some View {
            Rectangle().fill(colour).frame(width: width, height: 4)
        }
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(page.swiftUI)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    bar(8, colour(5))
                    bar(46, ink.swiftUI.opacity(0.9))
                }
                HStack(spacing: 5) {
                    bar(8, colour(2))
                    bar(28, colour(4))
                    bar(36, ink.swiftUI.opacity(0.5))
                }
                HStack(spacing: 5) {
                    bar(8, colour(1))
                    bar(62, ink.swiftUI.opacity(0.5))
                }
                HStack(spacing: 5) {
                    bar(8, colour(3))
                    bar(22, colour(6))
                    bar(18, colour(3))
                }
                HStack(spacing: 5) {
                    bar(8, colour(5))
                    bar(54, ink.swiftUI.opacity(0.9))
                    bar(20, colour(2))
                }
                bar(40, ink.swiftUI.opacity(0.35))
            }
            .padding(13)
        }
    }
}

private struct Segments: View {
    let look: OnboardingLook
    let selection: AppearanceChoice
    let options: [(AppearanceChoice, String, String)]
    let choose: (AppearanceChoice) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.0) { value, title, symbol in
                Button {
                    choose(value)
                } label: {
                    Label(title, systemImage: symbol)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(look.ink.swiftUI.opacity(value == selection ? 0.16 : 0))
                        )
                        .opacity(value == selection ? 1 : 0.7)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(value == selection ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Plate(look: look, isSelected: false))
    }
}

private struct SizeControl: View {
    let look: OnboardingLook
    let size: Double
    let set: (Double) -> Void

    var body: some View {
        HStack(spacing: 2) {
            button("minus", "Smaller", to: size - 1)
            Text("\(Int(size.rounded())) pt").font(.system(size: 13, weight: .medium)).monospacedDigit()
                .frame(width: 52)
            button("plus", "Bigger", to: size + 1)
        }
        .padding(4)
        .background(Plate(look: look, isSelected: false))
    }

    private func button(_ symbol: String, _ label: String, to next: Double) -> some View {
        Button {
            set(next)
        } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold))
                .frame(width: 32, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableButton())
        .disabled(!OnboardingModel.sizes.contains(next))
        .accessibilityLabel(label)
    }
}

private struct SwitchRow: View {
    let title: String
    let detail: String
    let look: OnboardingLook
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 12)).opacity(0.65)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .tint(look.accent.swiftUI)
        .padding(.vertical, 11)
    }
}

private struct KeyCap: View {
    let key: String
    let look: OnboardingLook

    var body: some View {
        Text(key)
            .font(.system(size: 13, weight: .medium))
            .frame(width: 27, height: 27)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(look.page.mixed(with: look.ink, 0.1).swiftUI)
                    .shadow(color: look.ink.swiftUI.opacity(0.28), radius: 0, y: 1.5))
    }
}

/// What controls sit on: the page, lifted a little toward the ink, solid
/// enough that the field behind never runs through the words.
private struct Plate: View {
    let look: OnboardingLook
    let isSelected: Bool

    static func fill(_ look: OnboardingLook, isSelected: Bool) -> Color {
        look.page.mixed(with: isSelected ? look.accent : look.ink, isSelected ? 0.16 : 0.055).swiftUI
    }

    var body: some View {
        RoundedRectangle(cornerRadius: 9)
            .fill(Self.fill(look, isSelected: isSelected))
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(
                        isSelected ? look.accent.swiftUI : look.ink.swiftUI.opacity(0.09),
                        lineWidth: isSelected ? 1.5 : 1))
    }
}

private struct Rule: View {
    let look: OnboardingLook
    var body: some View { Rectangle().fill(look.ink.swiftUI.opacity(0.09)).frame(height: 1) }
}

private struct ProminentButton: ButtonStyle {
    let look: OnboardingLook

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(look.onAccent.swiftUI)
            .padding(.horizontal, 20)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 9).fill(look.accent.swiftUI))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

private struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .opacity(configuration.isPressed ? 0.45 : 0.72)
            .frame(height: 30)
            .contentShape(Rectangle())
    }
}

private struct PressableButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Fades and lifts a view into place as its screen arrives, each a beat
/// after the one before, so the eye is led down the page once.
private struct Arriving: ViewModifier {
    let order: Int
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @State private var arrived = false

    func body(content: Content) -> some View {
        content
            .opacity(arrived || reducesMotion ? 1 : 0)
            .offset(y: arrived || reducesMotion ? 0 : 10)
            .onAppear {
                withAnimation(.easeOut(duration: 0.4).delay(0.06 + Double(order) * 0.055)) { arrived = true }
            }
    }
}

extension View {
    fileprivate func arriving(_ order: Int) -> some View { modifier(Arriving(order: order)) }
}
