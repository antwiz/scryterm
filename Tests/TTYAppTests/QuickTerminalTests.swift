import AppKit
import Carbon.HIToolbox
import Testing

@testable import TTYApp

@Test func aHotKeyIsModifiersAndAKey() {
    let key = HotKey("ctrl+grave")
    #expect(key?.keyCode == UInt32(kVK_ANSI_Grave))
    #expect(key?.modifiers == UInt32(controlKey))
    #expect(HotKey("Cmd + Shift + T") == HotKey("command+shift+t"), "spelling and spacing do not matter")
    #expect(HotKey("ctrl+`") == HotKey("ctrl+grave"))
    #expect(HotKey("alt+space")?.modifiers == UInt32(optionKey))
}

@Test func aHotKeyThatWouldSwallowTypingIsRefused() {
    #expect(HotKey("t") == nil, "a bare letter would be taken from every app")
    #expect(HotKey("f5") != nil, "a function key alone is fine")
    #expect(HotKey("ctrl+") == nil)
    #expect(HotKey("hyper+t") == nil)
    #expect(HotKey("ctrl+wat") == nil)
}

@Test func theQuickTerminalHangsFromTheTopAcrossTheScreen() {
    let visible = NSRect(x: 0, y: 40, width: 1440, height: 860)
    let frame = QuickTerminal.frame(in: visible, heightFraction: 0.4)
    #expect(frame == NSRect(x: 0, y: 900 - 344, width: 1440, height: 344))
    #expect(QuickTerminal.frame(in: visible, heightFraction: 3).height == 860, "never taller than the screen")
}
