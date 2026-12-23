import CoreText
import Foundation

/// What every installed font covers, asked of the system once.
///
/// Matching fonts against a codepoint is a round trip to the font daemon
/// that takes about 13 ms, and far longer once many are in a row. It runs
/// while a frame is built, and a screen of binary output holds thousands of
/// codepoints no font covers, so a search for each stopped the window for
/// minutes. The whole list costs about as much as seven searches, and after
/// it a lookup never leaves the process.
final class InstalledFonts: @unchecked Sendable {
    static let shared = InstalledFonts()

    private struct Entry {
        let name: String
        let characters: CharacterSet
    }

    private let center: NotificationCenter
    private let lock = NSLock()
    /// Nil until the first lookup: most sessions never need one.
    private var entries: [Entry]?
    private var loads = 0
    private var observer: (any NSObjectProtocol)?

    init(center: NotificationCenter = .default) {
        self.center = center
        // A font installed while the app runs has to be found without a
        // relaunch, as a search each time would have found it.
        observer = center.addObserver(
            forName: Notification.Name(kCTFontManagerRegisteredFontsChangedNotification as String),
            object: nil, queue: nil
        ) { [weak self] _ in self?.forget() }
    }

    deinit {
        if let observer { center.removeObserver(observer) }
    }

    /// How many times the list was read from the system.
    var loadCount: Int { lock.withLock { loads } }

    /// PostScript names of the fonts that claim `scalar`.
    func names(covering scalar: Unicode.Scalar) -> [String] {
        lock.withLock {
            let entries = self.entries ?? Self.load()
            if self.entries == nil {
                self.entries = entries
                loads += 1
            }
            return entries.filter { $0.characters.contains(scalar) }.map(\.name)
        }
    }

    private func forget() {
        lock.withLock { entries = nil }
    }

    private static func load() -> [Entry] {
        let collection = CTFontCollectionCreateFromAvailableFonts(nil)
        let descriptors = CTFontCollectionCreateMatchingFontDescriptors(collection) as? [CTFontDescriptor]
        return (descriptors ?? []).compactMap { descriptor in
            guard let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String,
                let characters = CTFontDescriptorCopyAttribute(descriptor, kCTFontCharacterSetAttribute)
                    as? CharacterSet
            else { return nil }
            return Entry(name: name, characters: characters)
        }
    }
}
