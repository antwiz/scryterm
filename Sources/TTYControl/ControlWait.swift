import Foundation

/// Waiting for a pane to come to rest, in short rounds.
///
/// Each round is an ordinary request that the app holds for a few seconds,
/// and the client asks again. One request held for as long as a build takes
/// would outlive a client that gave up: nothing tells the app it has gone.
extension ControlRequest {
    /// The longest the app holds one round.
    static let longestRound: TimeInterval = 8

    /// Asks until the pane is at rest or the round is over. Anything but a
    /// `wait` is asked once.
    public func answered(
        checkingEvery interval: Duration = .milliseconds(100), by ask: @Sendable () async -> ControlResponse
    ) async -> ControlResponse {
        let clock = ContinuousClock()
        // The number is whatever a client wrote.
        let round = min(max(0, timeout ?? Self.longestRound), Self.longestRound)
        let end = clock.now + .seconds(round)
        while true {
            let answer = await ask()
            guard command == .wait, answer.isStillWorking, clock.now < end else { return answer }
            try? await Task.sleep(for: interval)
        }
    }
}

extension ControlResponse {
    /// Whether a `wait` ran out before the pane came to rest.
    public var isStillWorking: Bool { ok && mood == "working" }
}

extension ControlSocket {
    /// Waits until `request`'s pane is at rest, for `timeout` seconds at
    /// most, or for as long as it takes. The answer is still working if the
    /// time ran out.
    public static func wait(_ request: ControlRequest, to path: String, timeout: TimeInterval?) throws
        -> ControlResponse
    {
        let end = timeout.map { ProcessInfo.processInfo.systemUptime + $0 }
        while true {
            let left = end.map { max(0, $0 - ProcessInfo.processInfo.systemUptime) }
            var round = request
            round.timeout = min(left ?? ControlRequest.longestRound, ControlRequest.longestRound)
            let answer = try send(round, to: path, timeout: ControlRequest.longestRound + 10)
            guard answer.isStillWorking, left.map({ $0 > 0 }) ?? true else { return answer }
        }
    }
}
