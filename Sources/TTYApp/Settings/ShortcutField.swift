import AppKit
import SwiftUI

/// The quick terminal's shortcut: what it is, and a button that takes the
/// next key pressed as the new one.
struct ShortcutField: View {
    @ObservedObject var model: SettingsModel
    @StateObject private var recorder = ShortcutRecorder()

    private var current: String {
        guard let text = model.settings.quickTerminalHotKey else { return "None" }
        // One that cannot be read is shown as written, beside why.
        return HotKey(text)?.symbols ?? text
    }

    var body: some View {
        HStack(spacing: 8) {
            if recorder.isRecording {
                Text(recorder.hint).foregroundStyle(.secondary)
                Button("Cancel") { recorder.stop() }
            } else {
                Text(current).foregroundStyle(model.settings.quickTerminalHotKey == nil ? .secondary : .primary)
                if model.settings.quickTerminalHotKey != nil {
                    Button("Clear") { model.settings.quickTerminalHotKey = nil }
                }
                Button("Record…") {
                    recorder.start(model: model)
                }
                .accessibilityLabel("Record a shortcut")
            }
        }
        .onDisappear { recorder.stop() }
    }
}

/// Listens for one key while a shortcut is being recorded.
@MainActor
final class ShortcutRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var hint = ""

    private static let prompt = "Press a shortcut"

    private weak var model: SettingsModel?
    private var monitor: Any?
    private var resigned: NSObjectProtocol?

    func start(model: SettingsModel) {
        guard !isRecording else { return }
        self.model = model
        hint = Self.prompt
        isRecording = true
        model.onRecordingShortcut?(true)
        // Before the menus see it, so a shortcut one of them has can still
        // be pressed here.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.press(event) }
            return nil
        }
        // The keys go elsewhere once another window has the keyboard.
        resigned = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    func stop() {
        guard isRecording else { return }
        isRecording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resigned { NotificationCenter.default.removeObserver(resigned) }
        monitor = nil
        resigned = nil
        model?.onRecordingShortcut?(false)
    }

    func press(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers.isEmpty, event.keyCode == 53 { return stop() }  // Escape
        guard let key = HotKey(event) else {
            hint = "Use ⌃, ⌥ or ⌘ with a key"
            return
        }
        model?.settings.quickTerminalHotKey = key.text
        stop()
    }
}
