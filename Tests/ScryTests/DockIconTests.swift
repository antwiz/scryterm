import Foundation
import Testing

@testable import scry

@Suite struct DockIconTests {
    @Test func onlyADayPageReplacesTheBundlesIcon() throws {
        let resources = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: resources) }
        #expect(DockIcon.file(for: .light, in: resources) == nil, "there is no day icon to show yet")

        let day = resources.appendingPathComponent("AppIconDay.icns")
        try Data([0]).write(to: day)
        #expect(DockIcon.file(for: .light, in: resources)?.lastPathComponent == day.lastPathComponent)
        #expect(DockIcon.file(for: .dark, in: resources) == nil)
        #expect(DockIcon.file(for: .light, in: nil) == nil)
    }
}
