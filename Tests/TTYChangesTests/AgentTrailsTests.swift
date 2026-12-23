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

    @Test func aFileTwoAgentsChangedIsContestedUntilItIsCommitted() {
        var trails = AgentTrails()
        trails.record(["a.swift", "b.swift"], by: 1, at: start)
        #expect(trails.contested.isEmpty)
        trails.record(["a.swift"], by: 2, at: start.addingTimeInterval(5))
        #expect(trails.contested == ["a.swift": [1, 2]])
        #expect(trails.contested(by: 2) == ["a.swift"])
        #expect(trails.contested(by: 3).isEmpty)
        // Long after the glow is gone the work is still tangled.
        trails.record(["c.swift"], by: 1, at: start.addingTimeInterval(trails.span * 10))
        #expect(trails.contested == ["a.swift": [1, 2]])
        trails.settle(uncommitted: ["b.swift", "c.swift"])
        #expect(trails.contested.isEmpty)
        // After the commit one more edit is one agent's again.
        trails.record(["a.swift"], by: 2, at: start.addingTimeInterval(trails.span * 10 + 1))
        #expect(trails.contested.isEmpty)
    }

    @Test func anUnattributedWriteContestsNothing() {
        var trails = AgentTrails()
        trails.record(["a.swift"], by: 1, at: start)
        trails.record(["a.swift"], by: nil, at: start.addingTimeInterval(1))
        #expect(trails.contested.isEmpty)
    }

    @Test func aReportNamesTheAuthorASnapshotCouldNotTell() {
        var trails = AgentTrails()
        trails.report("a.swift", by: 1, at: start)
        // Two agents at work: the snapshot itself knows nobody.
        trails.record(["a.swift", "b.swift"], by: nil, at: start.addingTimeInterval(1))
        #expect(trails.agent(of: "a.swift") == 1)
        #expect(trails.agent(of: "b.swift") == nil)
        // A later change to the same file is not the reported one.
        trails.record(["a.swift"], by: nil, at: start.addingTimeInterval(1 + trails.reportSpan))
        #expect(trails.agent(of: "a.swift") == nil)
        trails.report("a.swift", by: 2, at: start.addingTimeInterval(10))
        #expect(trails.contested == ["a.swift": [1, 2]])
    }

    @Test func settlingSomeFilesLeavesTheRest() {
        var trails = AgentTrails()
        for agent in [1, 2] { trails.record(["a.swift", "b.swift"], by: agent, at: start) }
        trails.settle(uncommitted: [], among: ["a.swift"])
        #expect(trails.contested == ["b.swift": [1, 2]])
    }

    @Test func anAgentThatHasGoneContestsNothing() {
        var trails = AgentTrails()
        for agent in [1, 2] { trails.record(["a.swift"], by: agent, at: start) }
        trails.keep(agents: [2])
        #expect(trails.contested.isEmpty)
    }
}
