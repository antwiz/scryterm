import Foundation
import Testing

@testable import TTYTheme

private let says: [String: [String]] = [
    "working": ["{command} for {elapsed}.", "Busy."],
    "failed": ["{last} failed: exit {exit}."],
    "any": ["In {dir}.", "Hello."],
]

@Test func aLineIsFilledWithItsFacts() {
    let facts: SpriteSpeech.Facts = [.command: "make", .elapsed: "3s"]
    #expect(SpriteSpeech.fill("{command} for {elapsed}.", facts) == "make for 3s.")
    #expect(SpriteSpeech.fill("{command} on {branch}.", facts) == nil, "a fact it lacks rules the line out")
    #expect(SpriteSpeech.fill("Curly {braces} stay.", facts) == "Curly {braces} stay.")
    #expect(SpriteSpeech.names("{dir} and {branch} and {nope}") == [.dir, .branch])
}

@Test func theMoodsLinesComeFirstAndAnyCoversTheRest() {
    let first = { (count: Int) in 0 }
    #expect(
        SpriteSpeech.line(
            from: says, mood: .working, facts: [.command: "make", .elapsed: "3s"],
            pick: first) == "make for 3s.")
    #expect(
        SpriteSpeech.line(from: says, mood: .failed, facts: [:], pick: first) == "Hello.",
        "a mood whose lines cannot be filled falls back to any")
    #expect(SpriteSpeech.line(from: says, mood: .idle, facts: [.dir: "~"], pick: first) == "In ~.")
}

@Test func aReportingSpriteOnlySaysLinesWithFacts() {
    let first = { (count: Int) in 0 }
    #expect(SpriteSpeech.line(from: says, mood: .working, facts: [:], factual: true, pick: first) == nil)
    #expect(SpriteSpeech.line(from: says, mood: .working, facts: [:], factual: false, pick: first) == "Busy.")
    #expect(SpriteSpeech.line(from: says, mood: .idle, facts: [.dir: "~"], factual: true, pick: first) == "In ~.")
}

@Test func aSecondClickSaysSomethingElse() {
    let facts: SpriteSpeech.Facts = [.command: "make", .elapsed: "3s"]
    let first = { (count: Int) in 0 }
    #expect(
        SpriteSpeech.line(
            from: says, mood: .working, facts: facts, avoiding: "make for 3s.",
            pick: first) == "Busy.")
    #expect(
        SpriteSpeech.line(from: says, mood: .idle, facts: [:], avoiding: "Hello.", pick: first) == "Hello.",
        "with only one line, it repeats rather than says nothing")
}

@Test func aSheetWithoutLinesSpeaksPlainly() {
    let line = SpriteSpeech.line(from: [:], mood: .failed, facts: [.last: "make", .exit: "2"], pick: { _ in 0 })
    #expect(line == "make failed with exit 2.")
}

@Test func durationsAreShort() {
    #expect(SpriteSpeech.duration(42) == "42s")
    #expect(SpriteSpeech.duration(192) == "3m 12s")
    #expect(SpriteSpeech.duration(3900) == "1h 5m")
}

@Test func aSheetsLinesAreParsedByTopic() throws {
    let sheet = try SpriteSheet(
        parsing: """
            colors
              k #000000
            says idle
              Quiet in {dir}.

              Nothing to do.
            says any
              Hi.
            animation idle
              k
            """)
    #expect(sheet.says["idle"] == ["Quiet in {dir}.", "Nothing to do."])
    #expect(sheet.says["any"] == ["Hi."])
    #expect(throws: SpriteSheet.ParseError.self) {
        try SpriteSheet(parsing: "colors\n  k #000000\nsays bored\n  Hm.\nanimation idle\n  k\n")
    }
}

@Test func aBubbleTakesTheThemesLook() throws {
    let theme = ResolvedTheme(
        Cascade([
            try StyleSheetParser.parse(
                """
                bubble { background: #102030; color: #ffffff; border-color: #ff0000; font-family: "Menlo";
                         font-size: 14; pixel: 3; duration: 6; max-width: 300; }
                """, file: "t.css")
        ]))
    #expect(theme.bubble.background == ThemeColor(hex: "#102030"))
    #expect(theme.bubble.borderColor == ThemeColor(hex: "#ff0000"))
    #expect(theme.bubble.fontFamily == "Menlo" && theme.bubble.fontSize == 14)
    #expect(theme.bubble.pixel == 3 && theme.bubble.duration == 6 && theme.bubble.maxWidth == 300)
    #expect(ResolvedTheme(Cascade([])).bubble == BubbleStyle())
}
