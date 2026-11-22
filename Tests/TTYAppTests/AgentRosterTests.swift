import Foundation
import Testing

@testable import TTYApp

@MainActor
struct AgentRosterTests {
    private final class Pane {
        var agent = true
    }

    @Test func eachAgentGetsItsOwnColourAndKeepsIt() {
        let roster = AgentRoster()
        let a = Pane()
        let b = Pane()
        let first = roster.member(for: a) { a.agent }
        let second = roster.member(for: b) { b.agent }
        #expect(first?.slot == 0)
        #expect(second?.slot == 1)
        #expect(roster.member(for: a) { a.agent } == first)
    }

    @Test func aPaneWithNoAgentHasNoColour() {
        let roster = AgentRoster()
        let pane = Pane()
        pane.agent = false
        #expect(roster.member(for: pane) { pane.agent } == nil)
        #expect(roster.live().isEmpty)
    }

    @Test func aColourGoesBackWhenItsAgentLeavesButItsSerialIsNeverReused() {
        let roster = AgentRoster()
        let a = Pane()
        let b = Pane()
        let gone = roster.member(for: a) { a.agent }!
        _ = roster.member(for: b) { b.agent }
        a.agent = false
        let c = Pane()
        let next = roster.member(for: c) { c.agent }!
        // The lowest free colour, so a lone agent always looks the same.
        #expect(next.slot == gone.slot)
        #expect(next.serial != gone.serial)
        #expect(roster.live().count == 2)
    }

    @Test func aClosedPaneLetsItsColourGo() {
        let roster = AgentRoster()
        var pane: Pane? = Pane()
        _ = roster.member(for: pane!) { true }
        pane = nil
        #expect(roster.live().isEmpty)
    }
}
