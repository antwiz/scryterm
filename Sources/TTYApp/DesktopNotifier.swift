import AppKit
import TTYAttention
@preconcurrency import UserNotifications

/// Somewhere notifications go. The system's notification centre in the app;
/// a recorder in tests, which have no bundle to post under.
@MainActor
public protocol NotificationPosting: AnyObject {
    func post(_ notice: DesktopNotice)
    func withdraw(_ ids: [String])
    /// Called with a notice's id when the user clicks it.
    var onActivate: ((String) -> Void)? { get set }
}

/// One notification: a line saying what wants the user, and where.
public struct DesktopNotice: Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    /// Notices from one pane stack together in Notification Center.
    public let thread: String
}

/// Turns attention in a pane nobody is looking at into a desktop
/// notification, and takes a click on one back to the pane.
///
/// It posts for what is already worth more than a badge -- a bell, a
/// program's own notification, a blocked agent, a failed command, which
/// `PaneAttention` rate-limits -- and once for an agent's turn ending
/// unseen, which is not an alert but is what running agents in the
/// background is for. Looking at the pane withdraws what it posted.
@MainActor
public final class DesktopNotifier {
    public var isEnabled = true
    /// Shows a pane whose notice was clicked: the app, its window, tab and
    /// focus.
    public var onReveal: ((TerminalView) -> Void)?

    private let poster: NotificationPosting
    private struct Posted {
        weak var pane: TerminalView?
        var ids: [String] = []
        var toldOfReply = false
    }
    private var posted: [ObjectIdentifier: Posted] = [:]

    public init(poster: NotificationPosting) {
        self.poster = poster
        poster.onActivate = { [weak self] id in self?.activate(id) }
    }

    /// The system's notification centre, when this process is an app that
    /// can post to it; nil for a bare executable.
    public static func system() -> DesktopNotifier? {
        SystemNotifications.isAvailable ? DesktopNotifier(poster: SystemNotifications()) : nil
    }

    /// A notice about something no pane owns -- a build that failed while
    /// the user was away. Grouped on its own thread.
    func announce(id: String, title: String, subtitle: String) {
        guard isEnabled else { return }
        poster.post(DesktopNotice(id: id, title: title, subtitle: subtitle, thread: "scry.ci"))
    }

    /// Posts, keeps or withdraws a pane's notices after its attention moved.
    ///
    /// `visible` overrides the real answer, for tests: they are never the
    /// active app, so no pane of theirs is ever in front of anyone.
    public func attentionChanged(in pane: TerminalView, raised: Bool, visible: Bool? = nil) {
        let key = ObjectIdentifier(pane)
        var record = posted[key] ?? Posted(pane: pane)
        defer { posted[key] = record.ids.isEmpty && !record.toldOfReply ? nil : record }

        if visible ?? pane.isVisibleToUser {
            poster.withdraw(record.ids)
            record.ids = []
            record.toldOfReply = false
            return
        }
        let reply = pane.attention.hasUnseenReply && !record.toldOfReply
        if !pane.attention.hasUnseenReply { record.toldOfReply = false }
        guard isEnabled, raised || reply, let notice = notice(for: pane, thread: key) else { return }
        if reply { record.toldOfReply = true }
        record.ids.append(notice.id)
        poster.post(notice)
    }

    /// What a notice for `pane` says, or nil when there is nothing to say.
    func notice(for pane: TerminalView, thread: ObjectIdentifier) -> DesktopNotice? {
        guard let summary = pane.attention.summary else { return nil }
        let place =
            pane.currentDirectory.map(TabDetails.abbreviate)
            ?? pane.session.withTerminal { $0.title }.map { Untrusted.text($0, limit: 80) }
        return DesktopNotice(
            id: UUID().uuidString,
            title: summary,
            subtitle: place ?? "",
            thread: String(describing: thread)
        )
    }

    private func activate(_ id: String) {
        guard let pane = posted.values.first(where: { $0.ids.contains(id) })?.pane else { return }
        onReveal?(pane)
    }
}

/// The system's notification centre.
///
/// `UNUserNotificationCenter.current()` raises an exception in a process
/// with no bundle, so nothing touches it unless ``isAvailable``. Permission
/// is asked for when the first notice is posted, not at launch: a question
/// that comes with its reason is the one people say yes to.
@MainActor
final class SystemNotifications: NSObject, NotificationPosting, UNUserNotificationCenterDelegate {
    var onActivate: ((String) -> Void)?
    private var authorization: Task<Bool, Never>?

    static var isAvailable: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func post(_ notice: DesktopNotice) {
        let center = UNUserNotificationCenter.current()
        if authorization == nil {
            authorization = Task { (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false }
        }
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.subtitle = notice.subtitle
        content.threadIdentifier = notice.thread
        content.sound = .default
        let request = UNNotificationRequest(identifier: notice.id, content: content, trigger: nil)
        Task {
            guard await authorization?.value == true else { return }
            try? await center.add(request)
        }
    }

    func withdraw(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
    }

    // Shown even while the app is frontmost: a notice is only ever posted
    // for a pane the user is not looking at, which may be in another tab.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let id = response.notification.request.identifier
        await MainActor.run { onActivate?(id) }
    }
}
