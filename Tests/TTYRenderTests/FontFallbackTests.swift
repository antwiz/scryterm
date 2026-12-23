import CoreText
import Foundation
import Testing

@testable import TTYRender

// Private-use codepoints have no script, so CoreText's cascade never looks
// for them in installed fonts and hands them to LastResort, which draws a
// "?" box. Prompt themes are built out of exactly these codepoints.

@Test func aFixedPitchFontIsPreferredForSymbols() {
    // STIX Two Math defines some of the same private-use codepoints as
    // terminal symbol fonts -- as unrelated math glyphs. A terminal symbol
    // font is cut to the grid; that is what tells them apart.
    let menlo = CTFontCreateWithName("Menlo" as CFString, 26, nil)
    let helvetica = CTFontCreateWithName("Helvetica" as CFString, 26, nil)
    #expect(FontStack.isFixedPitch(menlo))
    #expect(!FontStack.isFixedPitch(helvetica))
    for order in [[menlo, helvetica], [helvetica, menlo]] {
        let chosen = FontStack.preferredSymbolFont(among: order, near: "\u{E0A0}")
        #expect(chosen.map { CTFontCopyFamilyName($0) as String } == "Menlo")
    }
}

/// A private-use codepoint some installed font covers, if any on this Mac.
private func installedPrivateUseGlyph() -> Unicode.Scalar? {
    for value: UInt32 in [0xE0A0, 0xE12E, 0xE26E, 0xF179, 0xF015, 0xE5FA] {
        guard let scalar = Unicode.Scalar(value) else { continue }
        if FontStack.discoverFont(covering: scalar, size: 26) != nil { return scalar }
    }
    return nil
}

@Test(.enabled(if: installedPrivateUseGlyph() != nil, "no installed font has private-use symbols"))
func symbolsTheCascadeMissesComeFromAnInstalledFont() throws {
    let scalar = try #require(installedPrivateUseGlyph())
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    let used = fonts.fontNames(rendering: String(scalar), face: GlyphFace())
    #expect(!used.contains("LastResort"), "U+\(String(scalar.value, radix: 16)) fell to LastResort")
    #expect(fonts.rasterize(String(scalar), face: GlyphFace()) != nil)
}

@Test(.enabled(if: installedPrivateUseGlyph() != nil, "no installed font has private-use symbols"))
func privateUseCodepointsNeverTrustTheCascadesPick() {
    // The cascade does not always give up on private use: on a Mac with STIX
    // Two Math it confidently draws its math glyphs where a prompt meant a
    // clock, and a CJK font can map one to an empty glyph. Private-use
    // codepoints have no agreed meaning, so whatever the cascade picks is
    // arbitrary; the ranked choice is not.
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    for value: UInt32 in [0xE0A0, 0xE12E, 0xE18D, 0xE26E, 0xF179, 0xF015] {
        guard let scalar = Unicode.Scalar(value),
            let chosen = FontStack.discoverFont(covering: scalar, size: 26)
        else { continue }
        let expected = CTFontCopyPostScriptName(chosen) as String
        #expect(
            fonts.fontNames(rendering: String(scalar), face: GlyphFace()) == [expected],
            "U+\(String(value, radix: 16))")
    }
}

@Test(.enabled(if: installedPrivateUseGlyph() != nil, "no installed font has private-use symbols"))
func candidatesAreWholeFontsNotTheMatchingSlice() {
    // A font made from a matching result keeps the search's character set and
    // maps nothing else. Every candidate then measured as proportional -- no
    // "i" or "M" to measure -- and the tie went to STIX Two Math by name.
    for value: UInt32 in [0xE0A0, 0xE12E, 0xE18D, 0xE26E, 0xF179] {
        guard let scalar = Unicode.Scalar(value) else { continue }
        for font in FontStack.symbolCandidates(covering: scalar, size: 26) {
            let set = CTFontCopyCharacterSet(font) as CharacterSet
            #expect(
                set != CharacterSet(charactersIn: String(scalar)),
                "\(CTFontCopyPostScriptName(font)) is restricted to U+\(String(value, radix: 16))")
        }
    }
}

@Test(.enabled(if: installedPrivateUseGlyph() != nil, "no installed font has private-use symbols"))
func whenAFixedPitchFontCoversASymbolItIsTheOneChosen() {
    for value: UInt32 in [0xE0A0, 0xE12E, 0xE18D, 0xE26E, 0xF179, 0xF015] {
        guard let scalar = Unicode.Scalar(value),
            let chosen = FontStack.discoverFont(covering: scalar, size: 26)
        else { continue }
        let candidates = FontStack.symbolCandidates(covering: scalar, size: 26)
        if candidates.contains(where: FontStack.isFixedPitch) {
            #expect(
                FontStack.isFixedPitch(chosen),
                "U+\(String(value, radix: 16)) went to \(CTFontCopyPostScriptName(chosen))")
        }
    }
}

@Test func aCandidateMustHaveInkForTheCodepoint() {
    let menlo = CTFontCreateWithName("Menlo" as CFString, 26, nil)
    #expect(FontStack.hasInk(menlo, for: "a"))
    #expect(!FontStack.hasInk(menlo, for: " "))
    #expect(!FontStack.hasInk(menlo, for: "\u{E26E}"), "Menlo has no such glyph at all")
}

@Test func ordinaryTextNeverTriggersDiscovery() {
    // Discovery is a search of every installed font; it must only run when
    // the cascade has already given up.
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    for text in ["a", "é", "日", "🔥", "✔"] {
        _ = fonts.rasterize(text, face: GlyphFace())
    }
    #expect(fonts.discoveries == 0)
}

/// The fonts the system itself matches for `scalar`, asked one at a time.
private func systemMatches(_ scalar: Unicode.Scalar) -> Set<String> {
    let characters = CharacterSet(charactersIn: String(scalar)) as CFCharacterSet
    let request = CTFontDescriptorCreateWithAttributes([kCTFontCharacterSetAttribute: characters] as CFDictionary)
    let matches = CTFontDescriptorCreateMatchingFontDescriptors(request, nil) as? [CTFontDescriptor] ?? []
    return Set(
        matches.compactMap { CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String }
            .map { CTFontCreateWithName($0 as CFString, 26, nil) }
            .filter { FontStack.hasInk($0, for: scalar) }
            .map { CTFontCopyPostScriptName($0) as String }
            .filter { $0 != "LastResort" })
}

@Test func theListOfFontsFindsWhatTheSystemWouldMatch() {
    for value: UInt32 in [0xE0A0, 0xE12E, 0xE26E, 0xF179, 0xF8FF, 0xF0001, 0x0378] {
        guard let scalar = Unicode.Scalar(value) else { continue }
        let found = FontStack.symbolCandidates(covering: scalar, size: 26)
            .map { CTFontCopyPostScriptName($0) as String }
        #expect(Set(found) == systemMatches(scalar), "U+\(String(value, radix: 16))")
    }
}

@Test func manyUnknownCodepointsReadTheInstalledFontsOnce() {
    // A screen of binary output is thousands of these; asking the system
    // about each one stopped the window for as long as it took.
    let fonts = InstalledFonts()
    for value in UInt32(0xE000)..<0xE400 {
        guard let scalar = Unicode.Scalar(value) else { continue }
        _ = fonts.names(covering: scalar)
    }
    #expect(fonts.loadCount == 1)
}

@Test func aCodepointNoFontCoversIsLookedForOnce() {
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    for _ in 0..<3 { _ = fonts.rasterize("\u{0378}", face: GlyphFace()) }
    #expect(fonts.discoveries == 1)
}

@Test func installingAFontReadsTheListAgain() {
    let center = NotificationCenter()
    let fonts = InstalledFonts(center: center)
    _ = fonts.names(covering: "\u{E0A0}")
    center.post(name: Notification.Name(kCTFontManagerRegisteredFontsChangedNotification as String), object: nil)
    _ = fonts.names(covering: "\u{E0A0}")
    #expect(fonts.loadCount == 2)
}
