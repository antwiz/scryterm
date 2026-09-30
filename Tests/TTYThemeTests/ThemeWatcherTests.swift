import Dispatch
import Foundation
import Testing
@testable import TTYTheme

/// Collects the versions a watcher reports.
private final class Reports: @unchecked Sendable {
    private let lock = NSLock()
    private var results: [Result<Theme, any Error>] = []
    private let semaphore = DispatchSemaphore(value: 0)

    func record(_ result: Result<Theme, any Error>) {
        lock.withLock { results.append(result) }
        semaphore.signal()
    }

    /// Waits for one more report, returning false on timeout.
    @discardableResult
    func awaitNext(timeout: TimeInterval = 5) -> Bool {
        semaphore.wait(timeout: .now() + timeout) == .success
    }

    var names: [String] {
        lock.withLock { results.compactMap { try? $0.get().name } }
    }

    var failures: Int {
        lock.withLock { results.filter { if case .failure = $0 { true } else { false } }.count }
    }

    var count: Int { lock.withLock { results.count } }
}

private func theme(named name: String) -> String {
    #"{"name":"\#(name)","chrome":{"padding":11}}"#
}

private func temporaryPath() -> String {
    NSTemporaryDirectory() + "theme-watch-\(UUID().uuidString).json"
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
    try "{ this is not json".write(toFile: path, atomically: false, encoding: .utf8)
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
