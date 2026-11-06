import AppKit
import Testing
import TTYPty
import TTYRender
import TTYSession
@testable import TTYApp

@MainActor
private final class Recorder: NotificationPosting {
    var posted: [DesktopNotice] = []
    var withdrawn: [String] = []
    var onActivate: ((String) -> Void)?
    func post(_ notice: DesktopNotice) { posted.append(notice) }
    func withdraw(_ ids: [String]) { withdrawn += ids }
}

@MainActor
private func pane() throws -> TerminalView {
    let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
    let session = try TerminalSession(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "sleep 30"]),
        size: PtySize(columns: 30, rows: 6,
                      cellWidthPx: glyphs.glyphs.metrics.cellWidth,
                      cellHeightPx: glyphs.glyphs.metrics.cellHeight)
    )
    return try TerminalView(session: session, glyphs: glyphs, options: TerminalRenderer.Options())
}

@MainActor
@Test func anAlertNobodySawIsPostedWithWhatWantsTheUser() throws {
    let recorder = Recorder()
    let notifier = DesktopNotifier(poster: recorder)
    let view = try pane()
    defer { view.session.terminate() }

    view.receive([.notification(title: "Build", body: "tests passed")], visible: false)
    notifier.attentionChanged(in: view, raised: true)
    #expect(recorder.posted.count == 1)
    #expect(recorder.posted.first?.title == view.attention.summary)

    notifier.attentionChanged(in: view, raised: false)
    #expect(recorder.posted.count == 1, "a change that raised nothing posts nothing")
}

@MainActor
@Test func anAgentsTurnEndingUnseenIsPostedOnce() throws {
    let recorder = Recorder()
    let notifier = DesktopNotifier(poster: recorder)
    let view = try pane()
    defer { view.session.terminate() }

    view.session.withTerminal { $0.write("\u{1b}]2;◐ Fix the parser\u{07}") }
    view.pollTitle(visible: true)
    view.session.withTerminal { $0.write("\u{1b}]2;✳ Fix the parser\u{07}") }
    view.pollTitle(visible: false)
    #expect(view.attention.hasUnseenReply)

    notifier.attentionChanged(in: view, raised: false)
    notifier.attentionChanged(in: view, raised: false)
    #expect(recorder.posted.map(\.title) == ["Claude replied"], "not an alert, and said once")
}

@MainActor
@Test func turnedOffNothingIsPosted() throws {
    let recorder = Recorder()
    let notifier = DesktopNotifier(poster: recorder)
    notifier.isEnabled = false
    let view = try pane()
    defer { view.session.terminate() }
    view.receive([.bell], visible: false)
    notifier.attentionChanged(in: view, raised: true)
    #expect(recorder.posted.isEmpty)
}

@MainActor
@Test func aClickOnANoticeRevealsItsPane() throws {
    let recorder = Recorder()
    let notifier = DesktopNotifier(poster: recorder)
    let view = try pane()
    defer { view.session.terminate() }
    var revealed: TerminalView?
    notifier.onReveal = { revealed = $0 }

    view.receive([.bell], visible: false)
    notifier.attentionChanged(in: view, raised: true)
    recorder.onActivate?(try #require(recorder.posted.first?.id))
    #expect(revealed === view)

    revealed = nil
    recorder.onActivate?("someone else's")
    #expect(revealed == nil)
}

@MainActor
@Test func lookingAtThePaneWithdrawsWhatItPosted() throws {
    let recorder = Recorder()
    let notifier = DesktopNotifier(poster: recorder)
    let view = try pane()
    defer { view.session.terminate() }
    view.receive([.bell], visible: false)
    notifier.attentionChanged(in: view, raised: true)

    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = view
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(view)
    defer { window.orderOut(nil) }
    guard view.isVisibleToUser else { return }  // headless: no key window to give
    notifier.attentionChanged(in: view, raised: false)
    #expect(recorder.withdrawn == recorder.posted.map(\.id))
}
