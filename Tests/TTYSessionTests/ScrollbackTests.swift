import Foundation
import TTYPty
import TTYVT
import Testing

@testable import TTYSession

private func lines(_ count: Int) -> [UInt8] {
    (0..<count).flatMap { Array("line \($0) compiling Sources/Module\($0 % 37)/File\($0 % 211).swift\r\n".utf8) }
}

@Suite struct ScrollbackTests {
    @Test func aPaneKeepsFarMoreThanTheLibrarysOnePage() throws {
        let bare = try Terminal(columns: 80, rows: 24)
        bare.write(lines(20_000))
        #expect(bare.totalRows < 2_000, "the library's default is a page or so")

        let session = try TerminalSession(
            .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "sleep 30"]),
            size: PtySize(columns: 80, rows: 24), history: lines(20_000))
        defer { session.terminate() }
        #expect(session.withTerminal { $0.totalRows } > 20_000)
    }

    @Test func theLimitIsTheCallersAndZeroKeepsNone() throws {
        let session = try TerminalSession(
            .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "sleep 30"]),
            size: PtySize(columns: 80, rows: 24), history: lines(5_000), scrollbackLimit: 0)
        defer { session.terminate() }
        #expect(session.withTerminal { $0.totalRows } == 24)
    }

    @Test func historyIsCompressedOnceThePaneIsQuietAndReadsBackWhole() async throws {
        let terminal = try Terminal(columns: 80, rows: 24)
        terminal.setScrollbackLimit(bytes: 10_000_000)
        let lock = TerminalLock()
        let compressor = ScrollbackCompressor(terminal: terminal, lock: lock, idle: 0.02)
        lock.withLock { terminal.write(lines(10_000)) }
        let before = lock.withLock { terminal.memoryUsage }
        let text = try lock.withLock { try terminal.text() }
        #expect(before.compressedPages == 0)

        compressor.wake()
        for _ in 0..<500 where compressor.isPending { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!compressor.isPending, "nothing is scheduled once there is nothing to do")
        let after = lock.withLock { terminal.memoryUsage }
        #expect(after.compressedPages > 0)
        #expect(after.residentBytes < before.residentBytes / 2)
        #expect(try lock.withLock { try terminal.text() } == text)
    }

    @Test func compressionNeverWaitsForTheTerminal() async throws {
        let terminal = try Terminal(columns: 80, rows: 24)
        terminal.setScrollbackLimit(bytes: 10_000_000)
        terminal.write(lines(5_000))
        let lock = TerminalLock()
        let compressor = ScrollbackCompressor(terminal: terminal, lock: lock, idle: 0.01)
        // Stands in for a long parse or a frame being read.
        lock.withLock {
            compressor.wake()
            Thread.sleep(forTimeInterval: 0.1)
            #expect(terminal.memoryUsage.compressedPages == 0)
        }
        for _ in 0..<500 where compressor.isPending { try await Task.sleep(for: .milliseconds(10)) }
        #expect(lock.withLock { terminal.memoryUsage.compressedPages } > 0)
    }
}
