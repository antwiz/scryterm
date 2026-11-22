import Foundation
import Testing

@testable import TTYChanges

struct AgentTrailsTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1000)

    @Test func aChangeBelongsToTheOneAgentWorking() {
        #expect(AgentTrails.author(among: [3]) == 3)
        // The same agent seen twice -- two panes of one session -- is one.
        #expect(AgentTrails.author(among: [3, 3]) == 3)
    }

    @Test func aChangeWithTwoAgentsWorkingOrNoneIsNobodys() {
        #expect(AgentTrails.author(among: [3, 5]) == nil)
        #expect(AgentTrails.author(among: []) == nil)
    }

    @Test func eachPathRemembersWhoWroteItLast() {
        var trails = AgentTrails()
        trails.record(["a.swift", "b.swift"], by: 1, at: start)
        trails.record(["b.swift"], by: 2, at: start.addingTimeInterval(5))
        #expect(trails.agent(of: "a.swift") == 1)
        #expect(trails.agent(of: "b.swift") == 2)
        #expect(trails.latest == [1: "b.swift", 2: "b.swift"])
    }

    @Test func anUnattributedWriteTakesThePathButMovesNoAgent() {
        var trails = AgentTrails()
        trails.record(["a.swift"], by: 1, at: start)
        trails.record(["a.swift", "c.swift"], by: nil, at: start.addingTimeInterval(1))
        #expect(trails.agent(of: "a.swift") == nil)
        #expect(trails.writes["c.swift"] != nil)
        #expect(trails.latest == [1: "a.swift"])
    }

    @Test func oldWritesAreDroppedAndGoneAgentsForgotten() {
        var trails = AgentTrails()
        trails.record(["old.swift"], by: 1, at: start)
        trails.record(["new.swift"], by: 2, at: start.addingTimeInterval(trails.span + 1))
        #expect(trails.writes["old.swift"] == nil)
        trails.keep(agents: [2])
        #expect(trails.latest == [2: "new.swift"])
    }
}
