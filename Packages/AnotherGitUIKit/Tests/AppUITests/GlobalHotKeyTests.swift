import AppKit
import AppState
import Carbon.HIToolbox
import SwiftUI
import Testing
@testable import AppUI

/// One at a time: each test registers a real system-wide hot key.
@MainActor
@Suite(.serialized) struct GlobalHotKeyTests {
    static let f12 = String(UnicodeScalar(NSF12FunctionKey)!)

    static func defaults(_ test: String) throws -> UserDefaults {
        let suite = "io.github.quangdvn.AnotherGitUI.tests.GlobalHotKey.\(test.prefix { $0 != "(" })"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    static func key(_ characters: String, keyCode: Int, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                         characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(keyCode))!
    }

    @Test func aShortcutNeedsCommandOptionOrControlUnlessItIsAFunctionKey() throws {
        let f12 = try #require(HotKey(event: Self.key(Self.f12, keyCode: kVK_F12, [.control, .option, .command, .function])))
        #expect(f12 == HotKey(keyCode: UInt32(kVK_F12), modifiers: UInt32(controlKey | optionKey | cmdKey), display: "⌃⌥⌘F12"))
        #expect(HotKey(event: Self.key(Self.f12, keyCode: kVK_F5, [.function]))?.display == "F5")
        #expect(HotKey(event: Self.key("\r", keyCode: kVK_Return, [.shift, .command]))?.display == "⇧⌘↩")
        let letter = try #require(HotKey(event: Self.key("g", keyCode: kVK_ANSI_G, [.option, .command])))
        #expect(letter.modifiers == UInt32(optionKey | cmdKey))
        #expect(letter.display.hasPrefix("⌥⌘"))
        #expect(HotKey(event: Self.key("g", keyCode: kVK_ANSI_G)) == nil)
        #expect(HotKey(event: Self.key("G", keyCode: kVK_ANSI_G, [.shift])) == nil)
    }

    @Test func theShortcutIsSavedAndRestored() throws {
        let defaults = try Self.defaults(#function)
        let hotKey = HotKey(keyCode: UInt32(kVK_F12), modifiers: UInt32(controlKey | optionKey | cmdKey), display: "⌃⌥⌘F12")
        let controller = HotKeyController(defaults: defaults)
        #expect(controller.hotKey == nil)
        controller.set(hotKey)
        #expect(controller.registrationError == nil)
        #expect(HotKeyController(defaults: defaults).hotKey == hotKey)
        controller.set(nil)
        #expect(HotKeyController(defaults: defaults).hotKey == nil)
    }

    /// The event Carbon sends for a registered hot key, sent to the app directly.
    @Test func aPressReachesOnlyTheControllerThatRegisteredIt() throws {
        let first = HotKeyController(defaults: try Self.defaults(#function + "first"))
        let second = HotKeyController(defaults: try Self.defaults(#function + "second"))
        var presses: [String] = []
        first.onPress = { presses.append("first") }
        second.onPress = { presses.append("second") }
        first.set(HotKey(keyCode: UInt32(kVK_F12), modifiers: UInt32(controlKey | optionKey | cmdKey), display: "⌃⌥⌘F12"))

        #expect(Self.sendHotKeyPressed(id: first.identifier) == noErr)
        #expect(Self.sendHotKeyPressed(id: second.identifier) == noErr)
        #expect(Self.sendHotKeyPressed(id: 9_999) == OSStatus(eventNotHandledErr))
        #expect(presses == ["first", "second"])
    }

    @Test func aShortcutThatIsTakenIsReported() throws {
        let hotKey = HotKey(keyCode: UInt32(kVK_F11), modifiers: UInt32(controlKey | optionKey | cmdKey), display: "⌃⌥⌘F11")
        let first = HotKeyController(defaults: try Self.defaults(#function + "first"))
        let second = HotKeyController(defaults: try Self.defaults(#function + "second"))
        first.set(hotKey)
        second.set(hotKey)
        #expect(first.registrationError == nil)
        #expect(second.registrationError == "Another app already uses ⌃⌥⌘F11. Choose a different shortcut.")
    }

    /// Clicks and key presses through a window, as in Settings.
    @Test func theRecorderRecordsCancelsAndRemoves() throws {
        let controller = HotKeyController(defaults: try Self.defaults(#function))
        controller.onPress = {}
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 320, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = FirstMouseHostingView(rootView: HotKeyRecorder(controller: controller).padding(.horizontal, 20).frame(width: 320, height: 60, alignment: .leading))
        window.makeKeyAndOrderFront(nil)
        Self.settle()

        Self.click(NSPoint(x: 60, y: 30), in: window)
        Self.send(Self.key("g", keyCode: kVK_ANSI_G))
        #expect(controller.hotKey == nil, "a plain letter isn't recorded")
        Self.send(Self.key(Self.f12, keyCode: kVK_F12, [.control, .option, .command, .function]))
        #expect(controller.hotKey?.display == "⌃⌥⌘F12")
        #expect(controller.registrationError == nil)

        Self.click(NSPoint(x: 60, y: 30), in: window)
        Self.send(Self.key("\u{1B}", keyCode: kVK_Escape))
        #expect(controller.hotKey?.display == "⌃⌥⌘F12", "Esc keeps the shortcut")

        Self.click(NSPoint(x: 60, y: 30), in: window)
        Self.send(Self.key("\u{7F}", keyCode: kVK_Delete))
        #expect(controller.hotKey == nil)
    }

    @Test func rendersInLightAndDark() throws {
        let unset = HotKeyController(defaults: try Self.defaults(#function + "unset"))
        let set = HotKeyController(defaults: try Self.defaults(#function + "set"))
        set.set(HotKey(keyCode: UInt32(kVK_ANSI_G), modifiers: UInt32(optionKey | cmdKey), display: "⌥⌘G"))
        set.suspend()
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = VStack(alignment: .leading, spacing: 12) {
                HotKeyRecorder(controller: unset)
                HotKeyRecorder(controller: set)
            }
            .padding(24)
            .background(Theme.canvas)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.write(view, appearance: appearance, name: "hotkey-recorder-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    static func sendHotKeyPressed(id: UInt32) -> OSStatus {
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, EventAttributes(kEventAttributeNone), &event)
        defer { ReleaseEvent(event) }
        var hotKeyID = EventHotKeyID(signature: HotKeyController.signature, id: id)
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &hotKeyID)
        return SendEventToEventTarget(event, GetApplicationEventTarget())
    }

    /// Through the app, the way the recorder's local event monitor sees real key presses.
    static func send(_ event: NSEvent) {
        NSApp.sendEvent(event)
        settle()
    }

    static func click(_ point: NSPoint, in window: NSWindow) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            window.sendEvent(event)
        }
        settle()
    }

    static func settle() {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
    }
}

/// The test process is never the active app, so a click on its window only counts with first-mouse turned on.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
