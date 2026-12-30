import AppKit
import TTYAttention
import TTYTheme
import Testing

@testable import TTYApp

@Test func everyCreatureIsOneSizeAndUnlikeTheOthers() {
    for (index, art) in AgentMark.emblems.enumerated() {
        #expect(art.count == AgentMark.rows, "creature \(index)")
        #expect(art.allSatisfy { $0.count == AgentMark.columns && $0.allSatisfy { ".x".contains($0) } }, "\(index)")
        for other in AgentMark.emblems[(index + 1)...] {
            let differing = zip(art.joined(), other.joined()).filter { $0 != $1 }.count
            #expect(differing >= 8, "told apart without colour: \(art) and \(other)")
        }
    }
}

/// An agent in the waiting, done or failed colour reads as that state.
@MainActor
@Test(arguments: [ThemeAppearance.dark, .light])
func noAgentWearsAStatesColour(_ appearance: ThemeAppearance) throws {
    let themes = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("themes")
    let names = try FileManager.default.contentsOfDirectory(atPath: themes.path).filter { $0.hasSuffix(".css") }
    #expect(names.count >= 5)
    func distance(_ a: NSColor, _ b: NSColor) throws -> CGFloat {
        let (a, b) = (try #require(a.usingColorSpace(.sRGB)), try #require(b.usingColorSpace(.sRGB)))
        let parts = [
            a.redComponent - b.redComponent, a.greenComponent - b.greenComponent, a.blueComponent - b.blueComponent,
        ]
        return parts.map { $0 * $0 }.reduce(0, +).squareRoot() * 255
    }
    for name in names {
        let theme = ResolvedTheme(
            try Cascade.load(contentsOf: themes.appendingPathComponent(name).path, appearance: appearance))
        let palette = ChangesView.Palette(theme)
        for (slot, agent) in palette.agents.enumerated() {
            for state in [palette.mixed, palette.added, palette.removed] {
                #expect(try distance(agent, state) > 30, "\(name) \(appearance), agent \(slot)")
            }
            for other in palette.agents[(slot + 1)...] {
                #expect(try distance(agent, other) > 15, "\(name) \(appearance), agent \(slot)")
            }
        }
    }
}
