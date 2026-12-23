import Foundation
import Testing

@testable import TTYEditor

struct LanguageTests {
    @Test func filesAreKnownByNameAndExtension() {
        #expect(SourceLanguage.detect(fileName: "Sources/a/Main.swift").name == "Swift")
        #expect(SourceLanguage.detect(fileName: "README.md").isMarkdown)
        #expect(SourceLanguage.detect(fileName: "Makefile").name == "Makefile")
        #expect(SourceLanguage.detect(fileName: "app.tsx").name == "TypeScript")
        #expect(SourceLanguage.detect(fileName: ".zshrc").name == "Shell")
        #expect(SourceLanguage.detect(fileName: "notes.txt") == .plain)
        #expect(SourceLanguage.named("sh")?.name == "Shell")
        #expect(SourceLanguage.named("") == nil)
    }
}

struct HighlighterTests {
    private func kinds(_ text: String, _ file: String) -> [(TokenKind, String)] {
        let string = text as NSString
        return Highlighter.tokens(in: text, language: .detect(fileName: file)).map {
            ($0.kind, string.substring(with: $0.range))
        }
    }

    @Test func swiftCommentsStringsAndKeywordsAreTold() {
        let tokens = kinds("let x = \"a // b\" // note\nfunc f() -> Int { 42 }", "a.swift")
        #expect(tokens.contains { $0 == (.keyword, "let") })
        #expect(tokens.contains { $0 == (.string, "\"a // b\"") }, "a comment marker inside a string is string")
        #expect(tokens.contains { $0 == (.comment, "// note") })
        #expect(tokens.contains { $0 == (.type, "Int") })
        #expect(tokens.contains { $0 == (.number, "42") })
    }

    @Test func escapesAndMultilineStringsHoldTogether() {
        let tokens = kinds("s = \"say \\\"hi\\\"\"\nt = \"\"\"\nline\n\"\"\"", "a.swift")
        #expect(tokens.contains { $0 == (.string, "\"say \\\"hi\\\"\"") })
        #expect(tokens.contains { $0 == (.string, "\"\"\"\nline\n\"\"\"") })
    }

    @Test func aStringLeftOpenEndsAtTheLine() {
        let tokens = kinds("let a = \"open\nlet b = 1", "a.swift")
        #expect(tokens.contains { $0 == (.keyword, "let") && true })
        #expect(tokens.filter { $0.0 == .keyword }.count == 2, "the second line is still code")
    }

    @Test func aShellHashInsideAWordIsNotAComment() {
        let tokens = kinds("echo a#b # real\nexport PATH=$HOME/bin", "x.sh")
        #expect(tokens.contains { $0 == (.comment, "# real") })
        #expect(!tokens.contains { $0.1.hasPrefix("#b") })
        #expect(tokens.contains { $0 == (.attribute, "$HOME") })
    }

    @Test func dataFilesColourTheirKeys() {
        let json = kinds(#"{"name": "scry", "n": 2, "ok": true}"#, "a.json")
        #expect(json.contains { $0 == (.property, "\"name\"") })
        #expect(json.contains { $0 == (.string, "\"scry\"") })
        #expect(json.contains { $0 == (.literal, "true") })
        let yaml = kinds("name: scry\n  nested-key: 1 # why\n", "a.yml")
        #expect(yaml.contains { $0 == (.property, "name") })
        #expect(yaml.contains { $0 == (.property, "nested-key") })
        #expect(yaml.contains { $0 == (.comment, "# why") })
    }

    @Test func markupTagsAndAttributes() {
        let tokens = kinds(#"<a href="x">hi</a><!-- c -->"#, "a.html")
        #expect(tokens.contains { $0 == (.keyword, "a") })
        #expect(tokens.contains { $0 == (.property, "href") })
        #expect(tokens.contains { $0 == (.string, "\"x\"") })
        #expect(tokens.contains { $0 == (.comment, "<!-- c -->") })
    }

    @Test func markdownByLine() {
        let tokens = kinds("# Title\n\n- item with `code` and **bold**\n> quote\n```swift\nlet a = 1\n```\n", "a.md")
        #expect(tokens.contains { $0 == (.heading, "# Title") })
        #expect(tokens.contains { $0 == (.listMarker, "-") })
        #expect(tokens.contains { $0 == (.code, "`code`") })
        #expect(tokens.contains { $0 == (.strong, "**bold**") })
        #expect(tokens.contains { $0 == (.quote, "> quote") })
        #expect(tokens.contains { $0 == (.code, "let a = 1") }, "a fenced block's lines are code")
    }

    @Test func rangesAreUTF16() {
        let text = "// 🦊\nlet a = 1"
        let tokens = Highlighter.tokens(in: text, language: .detect(fileName: "a.swift"))
        let keyword = tokens.first { $0.kind == .keyword }
        #expect((text as NSString).substring(with: keyword!.range) == "let")
    }
}

struct TextFileTests {
    @Test func lineEndingsAreNormalizedAndRestored() throws {
        let data = Data("one\r\ntwo\r\n".utf8)
        let (text, file) = try TextFile.decode(data)
        #expect(text == "one\ntwo\n")
        #expect(file.lineEnding == .crlf)
        #expect(file.encode(text + "three\n") == Data("one\r\ntwo\r\nthree\r\n".utf8))
    }

    @Test func aByteOrderMarkSurvivesASave() throws {
        let data = Data([0xEF, 0xBB, 0xBF] + Array("hé\n".utf8))
        let (text, file) = try TextFile.decode(data)
        #expect(text == "hé\n")
        #expect(file.byteOrderMark)
        #expect(file.encode(text) == data)
    }

    @Test func latin1OpensAndSavesByteForByte() throws {
        let data = Data([0x63, 0x61, 0x66, 0xE9, 0x0A])
        let (text, file) = try TextFile.decode(data)
        #expect(text == "café\n")
        #expect(file.encoding == .isoLatin1)
        #expect(file.encode(text) == data)
        #expect(!file.canEncode("🦊"))
    }

    @Test func binaryAndHugeFilesAreRefused() {
        #expect(throws: TextFile.Failure.binary) { try TextFile.decode(Data([0x89, 0x50, 0x4E, 0x47, 0, 1])) }
        #expect(throws: TextFile.Failure.tooLarge) {
            try TextFile.decode(Data(count: TextFile.sizeLimit + 1))
        }
    }
}

struct FileLocationTests {
    @Test func linesAndColumnsAreReadOffTheEnd() {
        #expect(
            FileLocation.parse("Sources/a.swift:12:5") == FileLocation(path: "Sources/a.swift", line: 12, column: 5))
        #expect(FileLocation.parse("a.swift:12") == FileLocation(path: "a.swift", line: 12))
        #expect(FileLocation.parse("a.swift") == FileLocation(path: "a.swift"))
        #expect(FileLocation.from(fileURL: URL(string: "file:///tmp/a.swift#L30")!).line == 30)
    }

    @Test func anOffsetIsClampedToItsLine() {
        let text = "ab\ncdef\ng"
        #expect(FileLocation(path: "", line: 2, column: 3).offset(in: text) == 5)
        #expect(FileLocation(path: "", line: 2, column: 99).offset(in: text) == 7)
        #expect(FileLocation(path: "", line: 9).offset(in: text) == 9)
        #expect(FileLocation(path: "").offset(in: text) == nil)
    }

    @Test func pathsAreFoundInProse() {
        let text = "Updated `Sources/TTYApp/Editor.swift:42` and README.md, see (docs/a.md). Version 1.0.2 ok."
        let found = FileMention.find(in: text).map(\.location)
        #expect(found.contains(FileLocation(path: "Sources/TTYApp/Editor.swift", line: 42)))
        #expect(found.contains(FileLocation(path: "README.md")))
        #expect(found.contains(FileLocation(path: "docs/a.md")))
        #expect(!found.contains { $0.path == "1.0.2" }, "a version number is not a file")
        #expect(!found.contains { $0.path == "Version" })
    }
}

struct MixedLineEndingTests {
    @Test(arguments: [
        Data("a\nb\rc\nd\n".utf8), Data("a\r\nb\r\nc\nd\r\n".utf8), Data("a\r\nb\n".utf8), Data("a\rb\r\nc".utf8),
        Data([0xFE, 0xFF, 0, 0x61, 0, 0x0A]), Data([0xFF, 0xFE, 0x61, 0, 0x0A, 0]),
    ])
    func aFileSavedUntouchedIsTheSameBytes(_ data: Data) throws {
        let (text, file) = try TextFile.decode(data)
        #expect(file.encode(text) == data)
        #expect(file.saved(as: data).encode(text) == data)
    }

    @Test func anEditChangesOnlyTheLinesItTouched() throws {
        let (text, file) = try TextFile.decode(Data("one\r\ntwo\nthree\r\nfour\nfive\r\n".utf8))
        #expect(text == "one\ntwo\nthree\nfour\nfive\n")
        // Two edits apart, a line added, a line gone.
        let edited = "ONE\ntwo\nthree\nnew\nfour\nFIVE\n"
        let saved = file.encode(edited)
        #expect(saved == Data("ONE\r\ntwo\nthree\r\nnew\r\nfour\nFIVE\r\n".utf8))
        // And the next save goes by what this one wrote.
        #expect(file.saved(as: saved).encode(edited + "six\n") == saved + Data("six\r\n".utf8))
        #expect(file.encode("two\nfour\n") == Data("two\nfour\n".utf8))
        #expect(file.encode("") == Data())
    }

    @Test func aBigEndianFileStaysOne() throws {
        let (text, file) = try TextFile.decode(Data([0xFE, 0xFF, 0, 0x61]))
        #expect(file.encode(text + "é") == Data([0xFE, 0xFF, 0, 0x61, 0, 0xE9]))
    }
}
