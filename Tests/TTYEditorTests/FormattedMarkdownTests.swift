import Foundation
import Testing

@testable import TTYEditor

/// Applies an edit to the source, as the editor does.
private func apply(_ edit: FormattedMarkdown.SourceEdit, to source: String) -> String {
    let text = NSMutableString(string: source)
    for (range, string) in zip(edit.ranges, edit.strings).reversed() { text.replaceCharacters(in: range, with: string) }
    return text as String
}

/// Types `string` over `range` of the formatted text, returning the new source.
private func type(_ string: String, at range: NSRange, in source: String) -> String? {
    FormattedMarkdown(source).edit(replacing: range, with: string).map { apply($0, to: source) }
}

private func offset(of needle: String, in text: String) -> Int { (text as NSString).range(of: needle).location }

struct FormattedMarkdownTests {
    @Test func markersAreHiddenAndTextIsKept() {
        let doc = FormattedMarkdown("# Title\n\nSome **bold** and `code` and [a link](https://x.y).\n")
        #expect(doc.text == "Title\nSome bold and code and a link.")
        #expect(doc.runs.contains { $0.text == "Title" && $0.block == .heading(1) })
        #expect(doc.runs.contains { $0.text == "bold" && $0.inline.contains(.strong) })
        #expect(doc.runs.contains { $0.text == "code" && $0.inline.contains(.code) })
        #expect(doc.runs.contains { $0.text == "a link" && $0.link == "https://x.y" })
    }

    @Test func listsAndTasksGetDrawnMarkers() {
        let doc = FormattedMarkdown("- one\n- [x] done\n1. first\n")
        #expect(doc.text == "•\tone\n☑\tdone\n1.\tfirst")
        #expect(doc.runs.filter { $0.role == .marker }.allSatisfy { $0.source == nil })
    }

    @Test func aParagraphsLinesAreJoinedWithSpaces() {
        #expect(FormattedMarkdown("one\ntwo\n").text == "one two")
    }

    @Test func codeIsShownAsWritten() {
        let doc = FormattedMarkdown("```swift\nlet a = 1\nlet b = 2\n```\n")
        #expect(doc.text == "let a = 1\nlet b = 2")
        #expect(doc.runs.first?.block == .code(language: "swift"))
    }

    @Test func typingInsideTextEditsTheSourceThere() {
        let source = "# Title\n\nSome **bold** text.\n"
        let rendered = FormattedMarkdown(source).text
        let at = offset(of: "bold", in: rendered) + 2
        #expect(type("X", at: NSRange(location: at, length: 0), in: source) == "# Title\n\nSome **boXld** text.\n")
        let title = offset(of: "Title", in: rendered)
        #expect(
            type("Big ", at: NSRange(location: title, length: 0), in: source) == "# Big Title\n\nSome **bold** text.\n")
    }

    @Test func typingAfterBoldStaysBold() {
        let source = "**bold** after\n"
        let at = offset(of: " after", in: FormattedMarkdown(source).text)
        #expect(type("er", at: NSRange(location: at, length: 0), in: source) == "**bolder** after\n")
    }

    @Test func aSelectionAcrossMarksDeletesOnlyText() {
        let source = "a **bold** z\n"
        let rendered = FormattedMarkdown(source).text
        // "a bold z": select "a bold" and type "x".
        let range = NSRange(location: 0, length: offset(of: " z", in: rendered))
        #expect(type("x", at: range, in: source) == "x**** z\n")
    }

    @Test func anEditReachingADrawnMarkerIsRefused() {
        let doc = FormattedMarkdown("- item\n")
        #expect(doc.edit(replacing: NSRange(location: 0, length: 1), with: "") == nil, "the bullet is not text")
        let two = FormattedMarkdown("one\n\ntwo\n")
        let gap = offset(of: "\n", in: two.text)
        #expect(two.edit(replacing: NSRange(location: gap, length: 1), with: "") == nil)
    }

    @Test func enterMakesWhatTheBlockMeans() {
        let paragraph = "one two\n"
        let at = offset(of: " two", in: FormattedMarkdown(paragraph).text)
        #expect(type("\n", at: NSRange(location: at, length: 0), in: paragraph) == "one\n\n two\n")

        let list = "- one\n- two\n"
        let end = offset(of: "\n", in: FormattedMarkdown(list).text)
        #expect(type("\n", at: NSRange(location: end, length: 0), in: list) == "- one\n- \n- two\n")

        let numbered = "1. one\n"
        let numberedEnd = (FormattedMarkdown(numbered).text as NSString).length
        #expect(type("\n", at: NSRange(location: numberedEnd, length: 0), in: numbered) == "1. one\n2. \n")

        let code = "```\na\n```\n"
        #expect(type("\n", at: NSRange(location: 1, length: 0), in: code) == "```\na\n\n```\n")
    }

    @Test func anEnterAtTheEndLeavesAnEmptyParagraphToTypeIn() throws {
        let source = "one\n"
        let end = (FormattedMarkdown(source).text as NSString).length
        let edit = try #require(
            FormattedMarkdown(source).edit(replacing: NSRange(location: end, length: 0), with: "\n"))
        let after = apply(edit, to: source)
        let doc = FormattedMarkdown(after)
        let caret = doc.renderedOffset(forSource: edit.caret)
        #expect(caret > end, "the caret moves to a new line")
        #expect(type("x", at: NSRange(location: caret, length: 0), in: after)?.contains("one\n\nx") == true)
    }

    @Test func backspaceTakesAnEmptyParagraphBack() throws {
        let source = "one\n\n\ntwo\n"
        let doc = FormattedMarkdown(source)
        #expect(doc.text == "one\n\ntwo")
        // The caret sits in the empty paragraph at 4; backspace removes the break before it.
        let after = try #require(type("", at: NSRange(location: 3, length: 1), in: source))
        #expect(FormattedMarkdown(after).text == "one\ntwo")
    }

    @Test func offsetsMapBothWays() {
        let source = "# Title\n\nSome **bold** text.\n"
        let doc = FormattedMarkdown(source)
        let bold = offset(of: "bold", in: source)
        let rendered = doc.renderedOffset(forSource: bold)
        #expect((doc.text as NSString).substring(from: rendered).hasPrefix("bold"))
        #expect(doc.sourceOffset(forRendered: rendered) == bold)
    }

    @Test func escapesShowTheirCharacter() {
        let doc = FormattedMarkdown("a \\*b\\* c\n")
        #expect(doc.text == "a *b* c")
    }
}
