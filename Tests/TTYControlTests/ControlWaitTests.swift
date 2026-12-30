import Foundation
import Testing

@testable import TTYControl

/// A pane that works for so many questions and is then done.
private actor Pane {
    private var left: Int
    private(set) var asked = 0
    init(working: Int) { left = working }
    func answer() -> ControlResponse {
        asked += 1
        left -= 1
        return ControlResponse(mood: left >= 0 ? "working" : "done")
    }
}

private func waiting(for seconds: Double?) -> ControlRequest {
    var request = ControlRequest(.wait, pane: "4")
    request.timeout = seconds
    return request
}

@Test func aWaitIsAnsweredWhenThePaneComesToRest() async {
    let pane = Pane(working: 3)
    let answer = await waiting(for: 5).answered(checkingEvery: .milliseconds(1)) { await pane.answer() }
    #expect(answer.mood == "done")
    #expect(await pane.asked == 4)
}

@Test func aRoundEndsWhetherOrNotThePaneDoes() async {
    let start = ContinuousClock.now
    for seconds in [0.05, 0, -1] {
        let answer = await waiting(for: seconds).answered(checkingEvery: .milliseconds(1)) {
            ControlResponse(mood: "working")
        }
        #expect(answer.isStillWorking)
    }
    #expect(ContinuousClock.now - start < .seconds(5))
}

@Test func onlyAWaitIsAskedMoreThanOnceAndAFailureEndsIt() async {
    let pane = Pane(working: 3)
    _ = await ControlRequest(.list).answered { await pane.answer() }
    #expect(await pane.asked == 1)
    let gone = await waiting(for: 5).answered { .failure("no pane 4") }
    #expect(gone.error == "no pane 4")
}

/// The client's side, over a socket: rounds go on until the pane rests, or
/// its own time is up.
@Test func theClientAsksAgainUntilThePaneRestsOrItsTimeIsUp() async throws {
    let path = (NSTemporaryDirectory() as NSString).appendingPathComponent("ctl-\(UUID().uuidString.prefix(8)).sock")
    let pane = Pane(working: 3)
    let server = ControlServer(path: path) { request, _ in
        request.pane == "4" ? await pane.answer() : ControlResponse(mood: "working")
    }
    try server.start()
    defer { server.stop() }
    let rested = try await Task.detached { try ControlSocket.wait(waiting(for: nil), to: path, timeout: nil) }.value
    #expect(rested.mood == "done")
    #expect(await pane.asked == 4)

    let late = try await Task.detached {
        try ControlSocket.wait(ControlRequest(.wait, pane: "5"), to: path, timeout: 0.1)
    }.value
    #expect(late.isStillWorking)
}
