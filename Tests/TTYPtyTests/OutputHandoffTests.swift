import Darwin
import Dispatch
import Foundation
import Testing

@testable import TTYPty

private final class Received: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: [UInt8] = []
    private var largest = 0

    func append(_ buffer: UnsafeRawBufferPointer) {
        lock.withLock {
            bytes.append(contentsOf: buffer)
            largest = max(largest, buffer.count)
        }
    }

    var all: [UInt8] { lock.withLock { bytes } }
    var count: Int { lock.withLock { bytes.count } }
    var largestCall: Int { lock.withLock { largest } }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

/// Bytes whose order shows: a count, four bytes at a time.
private func numbered(_ count: Int) -> [UInt8] {
    (0..<UInt32(count / 4)).flatMap { value in withUnsafeBytes(of: value.bigEndian) { Array($0) } }
}

private func feed(_ handoff: OutputHandoff, _ bytes: ArraySlice<UInt8>, by size: Int = 1024) {
    var rest = bytes
    while !rest.isEmpty {
        Array(rest.prefix(size)).withUnsafeBytes { handoff.take($0) }
        rest = rest.dropFirst(size)
    }
}

@Test func outputSlowToParseIsHandedOverInOrderAndTakenBack() {
    let received = Received()
    let quick = Flag()
    let handoff = OutputHandoff(label: "test", qos: .userInitiated) { bytes in
        if !quick.isSet { usleep(UInt32(max(1, bytes.count / 100))) }
        received.append(bytes)
    }
    let output = numbered(1 << 20)
    #expect(!handoff.isHandingOver, "output starts in place")
    feed(handoff, output[..<(512 * 1024)])
    #expect(handoff.isHandingOver)
    quick.set()
    feed(handoff, output[(512 * 1024)...])
    // A busy machine can make quick parsing look slow for a while.
    var extra = 0
    while handoff.isHandingOver, extra < 200 {
        feed(handoff, output[..<(256 * 1024)], by: 16 * 1024)
        extra += 1
    }
    #expect(!handoff.isHandingOver)
    handoff.finish()
    #expect(received.all.prefix(output.count).elementsEqual(output))
    #expect(received.count == output.count + extra * 256 * 1024)
}

@Test func aFrameNeverWaitsForMoreThanASlice() {
    let received = Received()
    let handoff = OutputHandoff(label: "test", qos: .userInitiated) { bytes in
        usleep(UInt32(max(1, bytes.count / 100)))
        received.append(bytes)
    }
    feed(handoff, numbered(1 << 20)[...])
    handoff.finish()
    #expect(received.largestCall <= OutputHandoff.slice)
    #expect(received.count == 1 << 20)
}

@Test func readingAheadStopsAtABuffer() {
    // What is read ahead is what still prints after ^C.
    let gate = DispatchSemaphore(value: 0)
    let blocked = Flag()
    let received = Received()
    let handoff = OutputHandoff(label: "test", qos: .userInitiated) { bytes in
        if blocked.isSet { gate.wait() } else { usleep(UInt32(max(1, bytes.count / 100))) }
        received.append(bytes)
    }
    feed(handoff, numbered(256 * 1024)[...])
    #expect(handoff.isHandingOver)
    handoff.finish()
    blocked.set()

    let taken = Received()
    let done = DispatchSemaphore(value: 0)
    // Under the 256 KiB after which it would choose again, and wait.
    let chunk = [UInt8](repeating: 1, count: 1024)
    Thread {
        for _ in 0..<400 {
            chunk.withUnsafeBytes {
                handoff.take($0)
                taken.append($0)
            }
        }
        done.signal()
    }.start()
    usleep(300_000)
    // One buffer being parsed and one waiting behind it.
    #expect(taken.count <= 2 * OutputHandoff.capacity)
    for _ in 0..<1000 { gate.signal() }
    done.wait()
    handoff.finish()
    #expect(received.count == 256 * 1024 + 400 * 1024)
}

@Test func withNoCoreToSpareParsingComesBackInOrder() {
    let received = Received()
    let handoff = OutputHandoff(label: "test", qos: .userInitiated) { bytes in
        usleep(UInt32(max(1, bytes.count / 100)))
        received.append(bytes)
    }
    let output = numbered(512 * 1024)
    feed(handoff, output[..<(384 * 1024)])
    #expect(handoff.isHandingOver)
    var rest = output[(384 * 1024)...]
    while !rest.isEmpty {
        Array(rest.prefix(1024)).withUnsafeBytes { handoff.take($0, mayHandOver: false) }
        rest = rest.dropFirst(1024)
    }
    #expect(!handoff.isHandingOver)
    #expect(received.all == output, "in place, so all of it has been handled")
}

@Test func onlySoManyPanesReadAheadAtOnce() {
    let slots = ReadAheadSlots(2)
    #expect(slots.take())
    #expect(slots.take())
    #expect(!slots.take())
    slots.give()
    #expect(slots.take())
}
