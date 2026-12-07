import AppKit
import Foundation
import TTYPty
import TTYSession
import TTYVT
import Testing

@testable import TTYApp

private final class Clock: @unchecked Sendable {
    var time: TimeInterval = 100
}

/// What a pane would draw of its first row.
private func shown(_ frame: FrameState) throws -> String {
    try frame.withState { state in
        var text = ""
        let scratch = UnsafeMutableRawBufferPointer.allocate(byteCount: 64, alignment: 1)
        defer { scratch.deallocate() }
        try state.forEachRow { row in
            guard row.viewportY == 0 else { return }
            try row.forEachCell { cell in
                let length = try cell.graphemeUTF8(into: scratch)
                text += String(decoding: UnsafeRawBufferPointer(rebasing: scratch[0..<length]), as: UTF8.self)
            }
        }
        return text
    }
}

private func refresh(_ frame: FrameState, _ terminal: Terminal) throws {
    if try frame.beginUpdate(from: terminal) { try frame.endUpdate() }
}

@Suite struct FrameStateTests {
    private let clock = Clock()

    private func make() throws -> (Terminal, FrameState) {
        let clock = clock
        let terminal = try Terminal(columns: 20, rows: 2)
        let frame = try FrameState(now: { clock.time })
        terminal.setRenderHoldHandler { [unowned terminal] held in frame.setHeld(held, by: terminal) }
        return (terminal, frame)
    }

    @Test func aHalfDrawnFrameIsNeverShown() throws {
        let (terminal, frame) = try make()
        terminal.write("before")
        try refresh(frame, terminal)
        terminal.write("\u{1b}[?2026h\r\u{1b}[2K")
        try refresh(frame, terminal)
        #expect(try shown(frame) == "before")
        terminal.write("after!\u{1b}[?2026l")
        try refresh(frame, terminal)
        #expect(try shown(frame) == "after!")
    }

    /// The frame to leave up is the one the program finished, even if it was
    /// never drawn -- here it and the hold arrive in one write.
    @Test func theHeldFrameIsTheProgramsLastNotOurs() throws {
        let (terminal, frame) = try make()
        terminal.write("old")
        try refresh(frame, terminal)
        terminal.write("\r\u{1b}[2Kfinished\u{1b}[?2026h\r\u{1b}[2Khalf")
        try refresh(frame, terminal)
        #expect(try shown(frame) == "finished")
    }

    /// A program that lets go and takes hold again between two of our frames
    /// must not look frozen.
    @Test func backToBackHoldsShowEachFinishedFrame() throws {
        let (terminal, frame) = try make()
        terminal.write("\u{1b}[?2026h")
        for number in 1...3 {
            terminal.write("\r\u{1b}[2Kframe \(number)\u{1b}[?2026l\u{1b}[?2026h")
            try refresh(frame, terminal)
            #expect(try shown(frame) == "frame \(number)")
        }
    }

    @Test func aHoldThatIsNeverReleasedRunsOut() throws {
        let (terminal, frame) = try make()
        terminal.write("a\u{1b}[?2026h\rb")
        clock.time += 0.9
        #expect(!frame.holdHasExpired)
        // Setting the mode again does not push the deadline back.
        terminal.write("\u{1b}[?2026h")
        clock.time += 0.2
        #expect(frame.holdHasExpired)
        terminal.endRenderHold()
        frame.ignoreHold()
        #expect(!terminal.isRenderHeld)
        try refresh(frame, terminal)
        #expect(try shown(frame) == "b")
        // And the program can hold again afterwards.
        terminal.write("\u{1b}[?2026h\rc")
        try refresh(frame, terminal)
        #expect(try shown(frame) == "b")
    }

    @Test func aResizeEndsAHold() throws {
        let (terminal, frame) = try make()
        terminal.write("a\u{1b}[?2026h\rb")
        try terminal.resize(columns: 21, rows: 2, cellWidthPx: 8, cellHeightPx: 16)
        try refresh(frame, terminal)
        #expect(try shown(frame) == "b")
    }

    /// Writes on one thread and frames on another, as in the app: no tear and
    /// no deadlock.
    @Test func holdsAndFramesOnDifferentThreadsNeverTear() async throws {
        let session = try TerminalSession(
            .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "sleep 30"]),
            size: PtySize(columns: 20, rows: 2))
        defer { session.terminate() }
        let frame = try FrameState()
        session.setRenderHoldHandler { terminal, held in frame.setHeld(held, by: terminal) }
        session.withTerminal { $0.write("frame 0") }
        let writer = Task.detached {
            for number in 1...3000 {
                session.withTerminal { $0.write("\u{1b}[?2026h\r\u{1b}[2K") }
                session.withTerminal { $0.write("frame \(number)\u{1b}[?2026l") }
            }
        }
        for _ in 0..<1500 {
            if try session.withTerminal({ try frame.beginUpdate(from: $0) }) { try frame.endUpdate() }
            #expect(try shown(frame).hasPrefix("frame "))
        }
        await writer.value
    }
}

@MainActor
@Suite struct MouseMotionTests {
    @Test func motionWithinACellIsReportedOnce() throws {
        let terminal = try Terminal(columns: 20, rows: 5)
        terminal.write("\u{1b}[?1003h\u{1b}[?1006h")
        let encoder = try MouseEncoder()
        func move(_ x: CGFloat) -> Bool {
            encoder.sync(with: terminal)
            encoder.setSurfaceGeometry(screenWidth: 200, screenHeight: 100, cellWidth: 10, cellHeight: 20, padding: 0)
            return encoder.encode(action: .motion, button: nil, position: CGPoint(x: x, y: 5), modifiers: []) != nil
        }
        #expect(move(12))
        #expect(!move(14), "still the second cell")
        #expect(move(23))
        #expect(move(12), "back again is news")
    }

    /// A press is an event in its own right, wherever the pointer was.
    @Test func aPressInTheSameCellIsStillSent() throws {
        let terminal = try Terminal(columns: 20, rows: 5)
        terminal.write("\u{1b}[?1003h\u{1b}[?1006h")
        let encoder = try MouseEncoder()
        func send(_ action: MouseEncoder.Action, _ button: MouseEncoder.Button?) -> Bool {
            encoder.sync(with: terminal)
            encoder.setSurfaceGeometry(screenWidth: 200, screenHeight: 100, cellWidth: 10, cellHeight: 20, padding: 0)
            return encoder.encode(action: action, button: button, position: CGPoint(x: 12, y: 5), modifiers: []) != nil
        }
        #expect(send(.motion, nil))
        #expect(send(.press, .left))
        #expect(send(.release, .left))
        #expect(send(.press, .scrollUp))
        #expect(send(.press, .scrollUp), "a wheel turns more than once in a cell")
    }
}
