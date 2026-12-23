import SwiftUI
import TTYTheme

/// A tab's state mark in SwiftUI, from the same frames the tab bar draws.
struct StatusMark: View {
    let frames: [[String]]
    let colour: Color
    var cell: CGFloat = 3
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    /// Every mark takes the room of the largest, so a row of them lines up.
    private static let side = 5

    var body: some View {
        Group {
            if frames.count > 1, !reducesMotion {
                // The tab bar's own rate.
                TimelineView(.periodic(from: .now, by: 0.1)) { context in
                    drawing(frames[Int(context.date.timeIntervalSinceReferenceDate / 0.1) % frames.count])
                }
            } else {
                drawing(frames.first ?? [])
            }
        }
        .frame(width: CGFloat(Self.side) * cell, height: CGFloat(Self.side) * cell)
        .accessibilityHidden(true)
    }

    private func drawing(_ rows: [String]) -> some View {
        Canvas { context, size in
            // Half a cell off centre is a whole number of pixels at 2x only
            // for an even cell, so the origin is rounded.
            let left = ((size.width - CGFloat(rows.map(\.count).max() ?? 0) * cell) / 2).rounded()
            let top = ((size.height - CGFloat(rows.count) * cell) / 2).rounded()
            for (y, row) in rows.enumerated() {
                for (x, key) in row.enumerated() {
                    guard let tone = IconPart.toneKeys[key] else { continue }
                    let pixel = CGRect(
                        x: left + CGFloat(x) * cell, y: top + CGFloat(y) * cell, width: cell, height: cell)
                    context.fill(Path(pixel), with: .color(colour.opacity(tone)))
                }
            }
        }
    }
}

extension StatusSymbols {
    var title: String {
        switch self {
        case .theme: "Theme default"
        case .shapes: "Shapes"
        case .signs: "Signs"
        case .faces: "Faces"
        case .weather: "Weather"
        }
    }
}

extension StatusSymbols.Status {
    var title: String {
        switch self {
        case .working: "Working"
        case .waiting: "Waiting"
        case .finished: "Finished"
        case .failed: "Failed"
        }
    }
}
