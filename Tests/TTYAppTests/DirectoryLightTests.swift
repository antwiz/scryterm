import AppKit
import Foundation
import TTYChanges
import Testing

@testable import TTYApp

/// A repository's worth of folders on disk, read into a directory viewer
/// with `Sources` and `Sources/App` open.
@MainActor
private func viewer() async throws -> (DirectoryView, root: String) {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("scry-light-\(UUID().uuidString)")
    for file in ["Sources/App/Bar.swift", "Sources/App/Host.swift", "Sources/Core/Model.swift", "docs/notes.md"] {
        let url = base.appendingPathComponent(file)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x\n".utf8).write(to: url)
    }
    let root = RepositoryWatcher.realPath(base.path)
    let view = DirectoryView(frame: CGRect(x: 0, y: 0, width: ChangesView.width, height: 260))
    view.follow(root: root, here: nil)
    view.isActive = true
    try await settle { view.controller.tree?.listings[root] != nil }
    view.controller.toggle(root + "/Sources")
    try await settle { view.controller.tree?.listings[root + "/Sources"] != nil }
    view.controller.toggle(root + "/Sources/App")
    try await settle { view.controller.tree?.listings[root + "/Sources/App"] != nil }
    return (view, root)
}

@MainActor
/// Waits without holding the main actor, so the controller's hops run.
private func settle(_ done: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(5)
    while !done() {
        guard Date() < deadline else { throw CocoaError(.fileReadUnknown) }
        try await Task.sleep(for: .milliseconds(10))
    }
}

/// `Sources/App/Bar.swift` written by agent 7 a second before `now`.
private func light(root: String, present: Bool, at now: Date) -> DirectoryLight {
    var history = ChangeHistory()
    history.update([], at: now.addingTimeInterval(-10))
    let change = FileChange(
        path: "Sources/App/Bar.swift", status: .modified,
        hunks: [Hunk(oldStart: 1, oldCount: 0, newStart: 1, newCount: 6)],
        added: 6, lineCount: 12)
    history.update([change], at: now.addingTimeInterval(-1))
    var trails = AgentTrails()
    trails.record([change.path], by: 7, at: now.addingTimeInterval(-1))
    let agent = DirectoryLight.Agent(
        mark: AgentMark(colour: NSColor(srgbRed: 0.1, green: 0.85, blue: 0.75, alpha: 1)), glyph: "✳", present: present,
        working: present)
    return DirectoryLight(root: root, history: history, trails: trails, agents: [7: agent])
}

@MainActor
private func render(_ view: NSView) -> NSBitmapImageRep {
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    if let folder = ProcessInfo.processInfo.environment["SCRY_SHOTS"] {
        try? rep.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent("directory-light-\(UUID()).png"))
    }
    return rep
}

/// Pixels close to the agent's teal in a region, matched loosely: colour
/// management shifts what a view draws.
private func teal(in rep: NSBitmapImageRep, x: ClosedRange<Int>, y: ClosedRange<Int>) -> Int {
    var count = 0
    for py in y where py < rep.pixelsHigh {
        for px in x where px < rep.pixelsWide {
            guard let c = rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) else { continue }
            if c.greenComponent > 0.55, c.blueComponent > 0.45, c.redComponent < 0.45 { count += 1 }
        }
    }
    return count
}

@MainActor
@Test func anAgentsWriteLightsItsRowInItsColourWithItsMarkBeside() async throws {
    let (view, root) = try await viewer()
    defer { try? FileManager.default.removeItem(atPath: root) }
    let now = Date()
    view.now = { now }
    view.light = light(root: root, present: true, at: now)
    let rep = render(view)
    let scale = rep.pixelsWide / Int(view.bounds.width)
    // Rows: docs, Sources, App, Bar.swift, Host.swift, Core. Bar.swift is
    // the fourth.
    let row = (4 + 22 * 3) * scale...(4 + 22 * 4) * scale
    let left = 14 * scale...(Int(view.bounds.width) / 2) * scale
    let right = (Int(view.bounds.width) - 40) * scale...(Int(view.bounds.width) - 14) * scale
    #expect(teal(in: rep, x: left, y: row) > 50)
    #expect(teal(in: rep, x: right, y: row) > 50)

    // Its turn over, the agent's mark goes; the light stays until it fades.
    view.light = light(root: root, present: false, at: now)
    let resting = render(view)
    #expect(teal(in: resting, x: left, y: row) > 50)
    #expect(teal(in: resting, x: right, y: row) == 0)
}

@MainActor
@Test func aWriteNobodyCanBeSureOfLightsInTheAccentNotAnAgentsColour() async throws {
    let (view, root) = try await viewer()
    defer { try? FileManager.default.removeItem(atPath: root) }
    let now = Date()
    view.now = { now }
    var unclaimed = light(root: root, present: true, at: now)
    unclaimed.trails = AgentTrails()
    view.light = unclaimed
    let rep = render(view)
    // A stray antialiased pixel of the green counts may pass for teal; a
    // lit row is hundreds.
    #expect(teal(in: rep, x: 0...rep.pixelsWide - 1, y: 0...rep.pixelsHigh - 1) < 10)
}

@MainActor
@Test func aFileAnAgentCreatesInANewFolderShowsUpOpenAndLit() async throws {
    let (view, root) = try await viewer()
    defer { try? FileManager.default.removeItem(atPath: root) }
    // Written after the tree was read, in a folder that did not exist.
    try FileManager.default.createDirectory(atPath: root + "/Sources/New", withIntermediateDirectories: true)
    try Data("a\nb\n".utf8).write(to: URL(fileURLWithPath: root + "/Sources/New/Fresh.swift"))

    let now = Date()
    view.now = { now }
    var history = ChangeHistory()
    history.update([], at: now.addingTimeInterval(-10))
    let fresh = FileChange(
        path: "Sources/New/Fresh.swift", status: .untracked,
        hunks: [Hunk(oldStart: 0, oldCount: 0, newStart: 1, newCount: 2)], added: 2, lineCount: 2)
    history.update([fresh], at: now.addingTimeInterval(-1))
    var trails = AgentTrails()
    trails.record([fresh.path], by: 7, at: now.addingTimeInterval(-1))
    let agent = DirectoryLight.Agent(
        mark: AgentMark(colour: NSColor(srgbRed: 0.1, green: 0.85, blue: 0.75, alpha: 1)), glyph: "✳", present: true,
        working: true)
    view.light = DirectoryLight(root: root, history: history, trails: trails, agents: [7: agent])

    func shown() -> Bool {
        view.controller.tree?.rows.contains {
            if case .entry(let entry, _) = $0 { entry.path == root + "/Sources/New/Fresh.swift" } else { false }
        } == true
    }
    try await settle(shown)
    #expect(view.controller.tree?.isExpanded(root + "/Sources/New") == true)
    let rep = render(view)
    #expect(teal(in: rep, x: 0...rep.pixelsWide - 1, y: 0...rep.pixelsHigh - 1) > 100)
}

@MainActor
@Test func aShortTreeFollowsANewFolderOnceItIsListed() async throws {
    let (view, root) = try await viewer()
    defer { try? FileManager.default.removeItem(atPath: root) }
    // Three rows: docs, Sources, App, Bar, Host, Core do not fit.
    view.frame.size.height = 22 * 3 + 8
    let now = Date()
    view.now = { now }
    // A write nobody claims, so it lights in the accent: Host.swift, low in
    // the tree, which the view scrolls down to.
    let host = FileChange(
        path: "Sources/App/Host.swift", status: .modified,
        hunks: [Hunk(oldStart: 1, oldCount: 0, newStart: 1, newCount: 2)], added: 2, lineCount: 3)
    var history = ChangeHistory()
    history.update([], at: now.addingTimeInterval(-10))
    history.update([host], at: now.addingTimeInterval(-5))
    let agent = DirectoryLight.Agent(
        mark: AgentMark(colour: NSColor(srgbRed: 0.1, green: 0.85, blue: 0.75, alpha: 1)), glyph: "✳", present: true,
        working: true)
    view.light = DirectoryLight(root: root, history: history, trails: AgentTrails(), agents: [7: agent])
    _ = render(view)

    // Then the agent creates a file in a folder that sorts above everything
    // and has not been listed. The frame drawn before its listing arrives
    // cannot find it; the tree has to follow it once it can.
    try FileManager.default.createDirectory(atPath: root + "/Alpha", withIntermediateDirectories: true)
    try Data("a\nb\n".utf8).write(to: URL(fileURLWithPath: root + "/Alpha/Fresh.swift"))
    let fresh = FileChange(
        path: "Alpha/Fresh.swift", status: .untracked,
        hunks: [Hunk(oldStart: 0, oldCount: 0, newStart: 1, newCount: 2)], added: 2, lineCount: 2)
    history.update([host, fresh], at: now.addingTimeInterval(-1))
    var trails = AgentTrails()
    trails.record([fresh.path], by: 7, at: now.addingTimeInterval(-1))
    view.light = DirectoryLight(root: root, history: history, trails: trails, agents: [7: agent])
    _ = render(view)

    try await settle {
        view.controller.tree?.rows.contains {
            if case .entry(let entry, _) = $0 { entry.path == root + "/Alpha/Fresh.swift" } else { false }
        } == true
    }
    let rep = render(view)
    #expect(teal(in: rep, x: 0...rep.pixelsWide - 1, y: 0...rep.pixelsHigh - 1) > 100)
}
