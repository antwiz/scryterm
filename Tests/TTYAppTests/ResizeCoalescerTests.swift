import Foundation
import Testing

@testable import TTYApp

private let start = Date(timeIntervalSinceReferenceDate: 1000)
private func at(_ ms: Double) -> Date { start.addingTimeInterval(ms / 1000) }

@Test func aLoneResizeAppliesAtOnce() {
    var coalescer = ResizeCoalescer<Int>()
    #expect(coalescer.request(80, at: at(0)) == .apply(80))
    #expect(coalescer.request(90, at: at(500)) == .apply(90), "after a quiet spell, at once again")
}

@Test func aBurstAppliesItsFirstAndItsLast() {
    var coalescer = ResizeCoalescer<Int>()
    #expect(coalescer.request(80, at: at(0)) == .apply(80))
    #expect(coalescer.request(79, at: at(5)) == .hold(until: at(30)))
    #expect(coalescer.request(78, at: at(10)) == .hold(until: at(35)), "each step moves the deadline")
    #expect(coalescer.due(at: at(30)) == nil, "a timer the last step moved does nothing")
    #expect(coalescer.due(at: at(35)) == 78, "only the newest reaches the program")
    #expect(coalescer.due(at: at(40)) == nil, "and only once")
}

@Test func aLongDragStillUpdatesTheProgramAsItGoes() {
    // A step every display frame for half a second, with the timer firing
    // whenever a deadline passes between steps. A deadline that only ever
    // moved would hold the whole drag; this caps it at 100ms from the first.
    var coalescer = ResizeCoalescer<Int>()
    var timer: Date?
    var applied: [(ms: Double, value: Int)] = []
    func advance(to ms: Double) {
        if let due = timer, due <= at(ms) {
            timer = nil
            if let value = coalescer.due(at: due) {
                applied.append((due.timeIntervalSince(start) * 1000, value))
            }
        }
    }
    for step in 0..<30 {
        let ms = Double(step) * 16.7
        advance(to: ms)
        switch coalescer.request(200 - step, at: at(ms)) {
        case .apply(let value): applied.append((ms, value))
        case .hold(let until): timer = until
        }
    }
    advance(to: 10_000)

    #expect(applied.first?.value == 200, "the first step at once")
    #expect(applied.last?.value == 171, "the last step in the end")
    #expect(applied.count < 30 / 3, "a few SIGWINCHes, not one per step: \(applied.map(\.value))")
    let gaps = zip(applied, applied.dropFirst()).map { $1.ms - $0.ms }
    #expect(gaps.allSatisfy { $0 <= 101 }, "never more than 100ms behind: \(gaps)")
}

@Test func aFlushTakesWhatIsHeldAtOnce() {
    var coalescer = ResizeCoalescer<Int>()
    _ = coalescer.request(80, at: at(0))
    _ = coalescer.request(70, at: at(5))
    #expect(coalescer.flush(at: at(6)) == 70)
    #expect(coalescer.flush(at: at(7)) == nil)
    #expect(coalescer.request(60, at: at(8)) == .hold(until: at(33)), "just applied, so the next is held")
}

@Test func aBurstIsNeverMoreThanALongestBehindWhatWasApplied() {
    var coalescer = ResizeCoalescer<Int>()
    _ = coalescer.request(80, at: at(0))
    #expect(coalescer.request(79, at: at(20)) == .hold(until: at(45)))
    #expect(coalescer.request(78, at: at(90)) == .hold(until: at(100)), "capped from the last applied, at 0")
}
