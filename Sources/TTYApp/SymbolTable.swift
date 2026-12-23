import SwiftUI
import TTYTheme

/// The status symbols to choose from: a row for each set, a column for each
/// status. A click on a row takes the whole set; a click on one symbol takes
/// that symbol for its status and leaves the other three.
struct SymbolTable: View {
    struct Look {
        var ink: Color
        var accent: Color
        var fill: Color
        var selectedFill: Color
    }

    let choice: StatusSymbolChoice
    let sets: [StatusSymbols]
    let look: Look
    /// The theme's own marks, for the row that is the theme's.
    let themeIcons: ThemeIcons?
    let colour: (StatusSymbols.Status) -> Color
    let choose: (StatusSymbolChoice) -> Void

    private static let columnWidth: CGFloat = 66
    private static let inset: CGFloat = 8

    /// The sets worth listing under a theme. One that draws no marks of its
    /// own shows the plain shapes already, and they are not listed twice.
    static func sets(for choice: StatusSymbolChoice, themeIcons: ThemeIcons?) -> [StatusSymbols] {
        let themeHasOwn = themeIcons?.drawsOwn(.markWaiting) ?? false
        return StatusSymbols.allCases.filter { $0 != .shapes || themeHasOwn || choice.uses(.shapes) }
    }

    static func frames(_ status: StatusSymbols.Status, in set: StatusSymbols, themeIcons: ThemeIcons?) -> [[String]] {
        set.frames(status.mark) ?? themeIcons?.allFrames(status.mark) ?? StatusSymbols.shapes.frames(status.mark) ?? []
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                Spacer()
                ForEach(StatusSymbols.Status.allCases, id: \.self) { status in
                    Text(status.title).font(.system(size: 11, weight: .medium)).opacity(0.65)
                        .frame(width: Self.columnWidth)
                }
            }
            .padding(.trailing, Self.inset)
            .accessibilityHidden(true)
            ForEach(sets, id: \.self) { set in row(set) }
        }
    }

    private func row(_ set: StatusSymbols) -> some View {
        let isWhole = choice.isWhole && choice.set == set
        return ZStack(alignment: .trailing) {
            Button {
                choose(StatusSymbolChoice(set))
            } label: {
                Text(set.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 9).fill(isWhole ? look.selectedFill : look.fill)
                            .overlay(
                                RoundedRectangle(cornerRadius: 9)
                                    .strokeBorder(
                                        isWhole ? look.accent : look.ink.opacity(0.09), lineWidth: isWhole ? 1.5 : 1))
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(set.title), all statuses")
            .accessibilityAddTraits(isWhole ? .isSelected : [])
            HStack(spacing: 0) {
                ForEach(StatusSymbols.Status.allCases, id: \.self) { status in
                    Cell(
                        frames: Self.frames(status, in: set, themeIcons: themeIcons), colour: colour(status),
                        look: look,
                        // With a whole set the row says it.
                        isPicked: !choice.isWhole && choice.source(of: status) == set
                    ) {
                        var next = choice
                        next.pick(set, for: status)
                        choose(next)
                    }
                    .frame(width: Self.columnWidth)
                    .help("Use this symbol for \(status.title.lowercased())")
                    .accessibilityLabel("\(set.title), \(status.title.lowercased())")
                    .accessibilityAddTraits(choice.source(of: status) == set ? .isSelected : [])
                }
            }
            .padding(.trailing, Self.inset)
        }
        .frame(height: 34)
    }

    private struct Cell: View {
        let frames: [[String]]
        let colour: Color
        let look: Look
        let isPicked: Bool
        let pick: () -> Void
        @State private var isHovered = false

        var body: some View {
            Button(action: pick) {
                StatusMark(frames: frames, colour: colour)
                    .frame(width: 44, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(isPicked ? look.selectedFill : look.ink.opacity(isHovered ? 0.1 : 0))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(isPicked ? look.accent : .clear, lineWidth: 1.5))
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
        }
    }
}
