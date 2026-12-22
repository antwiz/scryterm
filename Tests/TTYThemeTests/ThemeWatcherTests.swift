import Dispatch
import Foundation
import Testing

@testable import TTYTheme

/// Collects the versions a watcher reports.
private final class Reports: @unchecked Sendable {
    private let lock = NSLock()
    private var results: [Result<Cascade, any Error>] = []
    private let semaphore = DispatchSemaphore(value: 0)

    func record(_ result: Result<Cascade, any Error>) {
        lock.withLock { results.append(result) }
        semaphore.signal()
    }

    /// Waits for one more report, returning false on timeout.
    @discardableResult
    func awaitNext(timeout: TimeInterval = 5) -> Bool {
        semaphore.wait(timeout: .now() + timeout) == .success
    }

    var names: [String] {
        lock.withLock { results.compactMap { try? $0.get().name ?? nil } }
    }

    var failures: Int {
        lock.withLock { results.filter { if case .failure = $0 { true } else { false } }.count }
    }

    var count: Int { lock.withLock { results.count } }

    var latest: Cascade? {
        lock.withLock { results.last.flatMap { try? $0.get() } }
    }
}

private func theme(named name: String) -> String {
    #"@theme "\#(name)"; terminal { padding: 11; }"#
}

private func temporaryPath() -> String {
    NSTemporaryDirectory() + "theme-watch-\(UUID().uuidString).css"
}

@Test func savingAThemeReportsTheNewVersion() throws {
    let path = temporaryPath()
    try theme(named: "First").write(toFile: path, atomically: false, encoding: .utf8)
    defer { try? FileManager.default.removeItem(atPath: path) }

    let reports = Reports()
    let watcher = ThemeWatcher(path: path) { reports.record($0) }
    watcher.start()
    defer { watcher.stop() }

    // Give the watch time to arm before writing.
    Thread.sleep(forTimeInterval: 0.2)
    try theme(named: "Second").write(toFile: path, atomically: false, encoding: .utf8)

    #expect(reports.awaitNext())
    #expect(reports.names.contains("Second"))
}

@Test func anAtomicSaveIsStillSeen() throws {
    // Editors write a temp file and rename it over the original, which leaves
    // the original descriptor pointing at an inode nothing will write to
    // again. A watcher that does not re-arm goes silent after the first save
    // -- and every editor saves this way, so it would look like hot reload
    // simply does not work.
    let path = temporaryPath()
    try theme(named: "Original").write(toFile: path, atomically: false, encoding: .utf8)
    defer { try? FileManager.default.removeItem(atPath: path) }

    let reports = Reports()
    let watcher = ThemeWatcher(path: path) { reports.record($0) }
    watcher.start()
    defer { watcher.stop() }
    Thread.sleep(forTimeInterval: 0.2)

    // `atomically: true` is exactly the write-then-rename an editor does.
    try theme(named: "Replaced").write(toFile: path, atomically: true, encoding: .utf8)
    #expect(reports.awaitNext())
    #expect(reports.names.contains("Replaced"))

    // And the watch survives it: a second atomic save is seen too. This is
    // the assertion that actually catches a missing re-arm.
    Thread.sleep(forTimeInterval: 0.3)
    try theme(named: "Again").write(toFile: path, atomically: true, encoding: .utf8)
    #expect(reports.awaitNext())
    #expect(reports.names.contains("Again"), "the watch did not survive a rename")
}

@Test func anInvalidThemeIsReportedAsAFailureNotACrash() throws {
    let path = temporaryPath()
    try theme(named: "Good").write(toFile: path, atomically: false, encoding: .utf8)
    defer { try? FileManager.default.removeItem(atPath: path) }

    let reports = Reports()
    let watcher = ThemeWatcher(path: path) { reports.record($0) }
    watcher.start()
    defer { watcher.stop() }
    Thread.sleep(forTimeInterval: 0.2)

    // A theme being edited is invalid a lot of the time.
    try "terminal { never closed".write(toFile: path, atomically: false, encoding: .utf8)
    #expect(reports.awaitNext())
    #expect(reports.failures >= 1)

    // And it recovers when the file becomes valid again.
    Thread.sleep(forTimeInterval: 0.2)
    try theme(named: "Fixed").write(toFile: path, atomically: false, encoding: .utf8)
    #expect(reports.awaitNext())
    #expect(reports.names.contains("Fixed"))
}

@Test func rapidWritesCollapseIntoOneReport() throws {
    // One save is several writes, and reading between them yields a truncated
    // file. Debouncing is what keeps a single save from producing a burst of
    // parse errors followed by the real thing.
    let path = temporaryPath()
    try theme(named: "Start").write(toFile: path, atomically: false, encoding: .utf8)
    defer { try? FileManager.default.removeItem(atPath: path) }

    let reports = Reports()
    let watcher = ThemeWatcher(path: path, debounceMilliseconds: 120) { reports.record($0) }
    watcher.start()
    defer { watcher.stop() }
    Thread.sleep(forTimeInterval: 0.2)

    for index in 0..<8 {
        try theme(named: "Burst\(index)").write(toFile: path, atomically: false, encoding: .utf8)
        Thread.sleep(forTimeInterval: 0.01)
    }

    #expect(reports.awaitNext())
    Thread.sleep(forTimeInterval: 0.4)
    #expect(reports.count <= 3, "eight writes should not be eight reports")
    #expect(reports.names.last == "Burst7", "the last write is what should win")
}

@Test func stoppingEndsReports() throws {
    let path = temporaryPath()
    try theme(named: "Live").write(toFile: path, atomically: false, encoding: .utf8)
    defer { try? FileManager.default.removeItem(atPath: path) }

    let reports = Reports()
    let watcher = ThemeWatcher(path: path) { reports.record($0) }
    watcher.start()
    Thread.sleep(forTimeInterval: 0.2)
    watcher.stop()
    Thread.sleep(forTimeInterval: 0.1)

    let before = reports.count
    try theme(named: "AfterStop").write(toFile: path, atomically: false, encoding: .utf8)
    Thread.sleep(forTimeInterval: 0.4)
    #expect(reports.count == before)
}

@Test func reloadNowReadsWithoutWaitingForAChange() throws {
    let path = temporaryPath()
    try theme(named: "Immediate").write(toFile: path, atomically: false, encoding: .utf8)
    defer { try? FileManager.default.removeItem(atPath: path) }

    let reports = Reports()
    let watcher = ThemeWatcher(path: path) { reports.record($0) }
    watcher.reloadNow()
    #expect(reports.names == ["Immediate"])
}

@Test func watchingAFileThatDoesNotExistYetWaitsForIt() throws {
    // A theme path can point at a file the user has not written yet, and the
    // watcher should pick it up rather than having to be restarted.
    let path = temporaryPath()
    defer { try? FileManager.default.removeItem(atPath: path) }

    let reports = Reports()
    let watcher = ThemeWatcher(path: path) { reports.record($0) }
    watcher.start()
    defer { watcher.stop() }

    Thread.sleep(forTimeInterval: 0.3)
    try theme(named: "Arrived").write(toFile: path, atomically: true, encoding: .utf8)

    #expect(reports.awaitNext(timeout: 6))
    #expect(reports.names.contains("Arrived"))
}

@Test func editingAnImportedFileIsSeen() throws {
    // A theme built on a base theme changes when the base does. Watching only
    // the file named on the command line would miss every such edit.
    let directory = NSTemporaryDirectory() + "theme-watch-\(UUID().uuidString)/"
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: directory) }

    try #"@theme "Base"; terminal { padding: 4; }"#
        .write(toFile: directory + "base.css", atomically: true, encoding: .utf8)
    try #"@import "base.css"; terminal { font-size: 13; }"#
        .write(toFile: directory + "mine.css", atomically: true, encoding: .utf8)

    let reports = Reports()
    let watcher = ThemeWatcher(path: directory + "mine.css") { reports.record($0) }
    watcher.start()
    defer { watcher.stop() }
    Thread.sleep(forTimeInterval: 0.3)

    try #"@theme "Base Edited"; terminal { padding: 9; }"#
        .write(toFile: directory + "base.css", atomically: true, encoding: .utf8)
    #expect(reports.awaitNext())
    #expect(reports.names.contains("Base Edited"), "an edit to an import should reload")
}

@Test func aNewlyAddedImportIsWatchedToo() throws {
    let directory = NSTemporaryDirectory() + "theme-watch-\(UUID().uuidString)/"
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: directory) }

    try #"@theme "Extra"; terminal { padding: 4; }"#
        .write(toFile: directory + "extra.css", atomically: true, encoding: .utf8)
    try "terminal { font-size: 13; }"
        .write(toFile: directory + "mine.css", atomically: true, encoding: .utf8)

    let reports = Reports()
    let watcher = ThemeWatcher(path: directory + "mine.css") { reports.record($0) }
    watcher.start()
    defer { watcher.stop() }
    Thread.sleep(forTimeInterval: 0.3)

    // The theme starts importing a file it did not before...
    try #"@import "extra.css"; terminal { font-size: 13; }"#
        .write(toFile: directory + "mine.css", atomically: true, encoding: .utf8)
    #expect(reports.awaitNext())
    Thread.sleep(forTimeInterval: 0.3)

    // ...and an edit to that file is now seen.
    try #"@theme "Extra Edited"; terminal { padding: 4; }"#
        .write(toFile: directory + "extra.css", atomically: true, encoding: .utf8)
    #expect(reports.awaitNext())
    #expect(reports.names.contains("Extra Edited"))
}

@Test func overridesStayOnTopAcrossReloads() throws {
    // Command-line flags must still win after the theme file is saved, or a
    // hot reload would silently undo them.
    let path = temporaryPath()
    try #"@theme "T"; terminal { font-size: 13; }"#.write(toFile: path, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(atPath: path) }

    var overrides = ThemeOverrides()
    overrides.fontSize = 20
    let reports = Reports()
    let watcher = ThemeWatcher(path: path, overrides: overrides) { reports.record($0) }
    watcher.start()
    defer { watcher.stop() }
    Thread.sleep(forTimeInterval: 0.2)

    try #"@theme "T2"; terminal { font-size: 15; }"#.write(toFile: path, atomically: true, encoding: .utf8)
    #expect(reports.awaitNext())
    let latest = try #require(reports.latest)
    #expect(ResolvedTheme(latest).fontSize == 20)
}

@Test func aReloadKeepsTheAppearanceItWatchesFor() throws {
    let path = temporaryPath()
    try #"@theme "T"; terminal { background: #808080; }"#.write(toFile: path, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(atPath: path) }

    let reports = Reports()
    let watcher = ThemeWatcher(path: path, appearance: .light) { reports.record($0) }
    watcher.start()
    defer { watcher.stop() }
    Thread.sleep(forTimeInterval: 0.2)

    try #"@theme "T2"; terminal { background: light-dark(#fff, #000); }"#
        .write(toFile: path, atomically: true, encoding: .utf8)
    #expect(reports.awaitNext())
    let latest = try #require(reports.latest)
    #expect(ResolvedTheme(latest).background == ThemeColor(hex: "#ffffff"))
}
