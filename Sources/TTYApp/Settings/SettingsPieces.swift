import AppKit
import SwiftUI
import TTYConfig
import TTYTheme

// The rows the settings panes are built from.

/// A label with a line under it that says what the setting does.
struct Described: View {
    let title: String
    let detail: String

    init(_ title: String, _ detail: String) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A section's footer. A grouped form sets one against the right edge unless
/// it fills the width.
struct Footnote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        // A key, so the backticks in it set code in monospace.
        Text(LocalizedStringKey(text)).font(.caption).foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Problem: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
    }
}

/// A value the theme decides until the user changes it. The theme's is shown
/// with its control, and changing that is what makes it the user's.
struct ThemeRow<Control: View>: View {
    @ObservedObject var model: SettingsModel
    let key: String
    let label: String
    @Binding var value: Double?
    /// The theme's own value; nil when it cannot be told.
    let theme: Double?
    /// Where the control starts when the theme's value is not known.
    let fallback: Double
    let format: (Double) -> String
    @ViewBuilder let control: (Binding<Double>) -> Control

    var body: some View {
        LabeledContent(label) {
            HStack(spacing: 8) {
                if value == nil {
                    Text("From theme").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("Use Theme's") { value = nil }.controlSize(.small)
                        .accessibilityLabel("Use the theme's \(label.lowercased())")
                }
                if let shown = value ?? theme {
                    Text(format(shown)).monospacedDigit()
                        .foregroundStyle(value == nil ? Color.secondary : Color.primary)
                        .frame(minWidth: 44, alignment: .trailing)
                }
                control(Binding(get: { value ?? theme ?? fallback }, set: { value = $0 })).labelsHidden()
                Pinned(model: model, keys: [key])
            }
        }
    }
}

struct FontPicker: View {
    @ObservedObject var model: SettingsModel
    let key: String
    @Binding var value: String?
    let themeFont: String?
    let families: [String]

    var body: some View {
        HStack {
            Picker("Font", selection: $value) {
                Text(themeFont.map { "From theme (\($0))" } ?? "From theme").tag(String?.none)
                Divider()
                // A font the file names that is not installed is still what
                // it says.
                if let value, !families.contains(value) { Text(value).tag(String?.some(value)) }
                ForEach(families, id: \.self) { Text($0).tag(String?.some($0)) }
            }
            Pinned(model: model, keys: [key])
        }
    }
}

/// A whole number to type or step.
struct NumberField: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let label: String

    var body: some View {
        HStack(spacing: 6) {
            TextField(
                label,
                value: Binding(get: { value }, set: { value = min(max($0, range.lowerBound), range.upperBound) }),
                format: .number.grouping(.never)
            )
            .labelsHidden().multilineTextAlignment(.trailing).monospacedDigit().frame(width: 36)
            Stepper(label, value: $value, in: range).labelsHidden()
        }
    }
}

/// The themes, all in view, with the one in use outlined.
struct ThemeGallery: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        let selected = model.themeInUse
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 4), spacing: 8
            ) {
                ForEach(model.galleryThemes) { entry in card(entry, isSelected: selected == entry.path) }
            }
            if let selected, !model.themes.contains(where: { $0.path == selected }) {
                Text("Using \((selected as NSString).abbreviatingWithTildeInPath)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
    }

    private func card(_ entry: ThemeCatalog.Entry, isSelected: Bool) -> some View {
        Button {
            model.choose(themeAt: entry.path)
        } label: {
            VStack(spacing: 6) {
                Swatch(entry: entry).frame(height: 52)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2.5)
                            .padding(-3))
                Text(entry.title).font(.caption).fontWeight(isSelected ? .semibold : .regular)
                    .lineLimit(2, reservesSpace: true).multilineTextAlignment(.center)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(entry.summary ?? entry.title)
        .accessibilityLabel(entry.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A theme in miniature: its background, a line of text in its foreground,
/// and its eight normal colours. A theme with a day and a night is shown as
/// both, side by side, with half the colours each.
private struct Swatch: View {
    let entry: ThemeCatalog.Entry

    var body: some View {
        HStack(spacing: 0) {
            if let day = entry.day {
                page(day.background, day.foreground, day.palette, colours: 0..<4)
                page(entry.background, entry.foreground, entry.palette, colours: 4..<8)
            } else {
                page(entry.background, entry.foreground, entry.palette, colours: 0..<8)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
    }

    private func page(
        _ background: ThemeColor, _ foreground: ThemeColor, _ palette: [ThemeColor], colours: Range<Int>
    ) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(color(background))
            VStack(alignment: .leading, spacing: 4) {
                Text("$ ls").font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(color(foreground))
                HStack(spacing: 2) {
                    ForEach(colours, id: \.self) { index in
                        Rectangle()
                            .fill(color(palette[safe: index] ?? foreground))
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

/// A note that the command line has the final say on a setting.
struct Pinned: View {
    @ObservedObject var model: SettingsModel
    let keys: [String]

    var body: some View {
        if !model.pinned.isDisjoint(with: keys) {
            Image(systemName: "terminal")
                .foregroundStyle(.secondary)
                .help("Set on the command line, which wins until Scry restarts.")
        }
    }
}

extension Array {
    fileprivate subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
