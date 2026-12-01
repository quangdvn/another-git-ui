import AppKit
import AppState
import Carbon.HIToolbox
import Observation

/// A key with modifiers, kept as Carbon codes so it can be registered as a system-wide hot key.
public struct HotKey: Equatable, Sendable {
    public var keyCode: UInt32
    /// Carbon modifier bits: `cmdKey`, `optionKey`, `controlKey` and `shiftKey`.
    public var modifiers: UInt32
    /// As it was shown when recorded, such as "⌥⌘G".
    public var display: String

    public init(keyCode: UInt32, modifiers: UInt32, display: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.display = display
    }

    /// The shortcut a key press in the recorder makes. Nil when it can't be global: it needs ⌘, ⌥ or ⌃,
    /// unless it's a function key.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let isFunctionKey = Self.functionKeys[Int(event.keyCode)] != nil
        guard isFunctionKey || !flags.isDisjoint(with: [.command, .option, .control]) else { return nil }
        var modifiers = 0
        if flags.contains(.command) { modifiers |= cmdKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.control) { modifiers |= controlKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        // macOS's order: ⌃ ⌥ ⇧ ⌘.
        let symbols = [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            .filter { flags.contains($0.0) }.map(\.1).joined()
        let key = Self.functionKeys[Int(event.keyCode)] ?? Self.namedKeys[Int(event.keyCode)]
            ?? event.characters(byApplyingModifiers: [])?.uppercased() ?? "?"
        self.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(modifiers), display: symbols + key)
    }

    init?(propertyList: Any?) {
        guard let dictionary = propertyList as? [String: Any],
              let keyCode = dictionary["keyCode"] as? Int, let modifiers = dictionary["modifiers"] as? Int,
              let display = dictionary["display"] as? String
        else {
            return nil
        }
        self.init(keyCode: UInt32(keyCode), modifiers: UInt32(modifiers), display: display)
    }

    var propertyList: [String: Any] {
        ["keyCode": Int(keyCode), "modifiers": Int(modifiers), "display": display]
    }

    private static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
        kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13",
        kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    private static let namedKeys: [Int: String] = [
        kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "⎋",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ]
}

/// The system-wide shortcut that shows or hides the app, through Carbon's `RegisterEventHotKey`, which needs no
/// Accessibility permission. There's no default: the user picks one in Settings, so the app never takes over
/// a combination another app uses.
@MainActor
@Observable
public final class HotKeyController {
    public private(set) var hotKey: HotKey?
    /// Why macOS didn't take the shortcut, such as another app having registered it first.
    public private(set) var registrationError: String?

    /// Opens the main window. Set by a view that's always there (the menu-bar label), because only views can
    /// open SwiftUI windows.
    @ObservationIgnored public var openMainWindow: (() -> Void)?
    /// What a press does; tests replace it.
    @ObservationIgnored var onPress: (() -> Void)?
    @ObservationIgnored private var hotKeyRef: EventHotKeyRef?
    @ObservationIgnored private var handlerRef: EventHandlerRef?
    @ObservationIgnored private let defaults: UserDefaults

    nonisolated static let signature: OSType = 0x4147_5549 // "AGUI"
    private static var lastIdentifier: UInt32 = 0
    /// Tells this controller's presses from another's; the handler passes other IDs on.
    nonisolated let identifier: UInt32

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        Self.lastIdentifier += 1
        identifier = Self.lastIdentifier
        hotKey = HotKey(propertyList: defaults.object(forKey: SettingsKey.globalHotKey))
        onPress = { [weak self] in self?.toggleApp() }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), handleHotKey, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
        register()
    }

    isolated deinit {
        unregister()
        if let handlerRef {
            RemoveEventHandler(handlerRef)
        }
    }

    /// Saves and registers the shortcut; nil turns it off.
    public func set(_ hotKey: HotKey?) {
        self.hotKey = hotKey
        if let hotKey {
            defaults.set(hotKey.propertyList, forKey: SettingsKey.globalHotKey)
        } else {
            defaults.removeObject(forKey: SettingsKey.globalHotKey)
        }
        register()
    }

    /// While the recorder listens, so that pressing the current shortcut records it instead of hiding the app.
    public func suspend() {
        unregister()
    }

    public func resume() {
        register()
    }

    func pressed() {
        uiLog.notice("hotkey: pressed")
        onPress?()
    }

    /// Hides the app when it's in front with a window; otherwise brings the main window up, opening it if it was closed.
    private func toggleApp() {
        if NSApp.isActive, NSApp.keyWindow?.isVisible == true {
            NSApp.hide(nil)
        } else {
            NSApp.unhide(nil)
            openMainWindow?()
            NSApp.activate()
        }
    }

    private func register() {
        unregister()
        guard let hotKey else {
            registrationError = nil
            return
        }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(hotKey.keyCode, hotKey.modifiers, EventHotKeyID(signature: Self.signature, id: identifier), GetApplicationEventTarget(), 0, &ref)
        if status == noErr {
            hotKeyRef = ref
            registrationError = nil
            uiLog.notice("hotkey: registered \(hotKey.display, privacy: .public)")
        } else {
            registrationError = status == eventHotKeyExistsErr
                ? "Another app already uses \(hotKey.display). Choose a different shortcut."
                : "macOS didn't accept \(hotKey.display) (error \(status))."
            uiLog.error("hotkey: \(hotKey.display, privacy: .public) not registered: \(status, privacy: .public)")
        }
    }

    private func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }
}

/// Carbon delivers hot keys to the application event target on the main thread.
private func handleHotKey(_ call: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    var id = EventHotKeyID()
    guard let event, let userData,
          GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                            MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr
    else {
        return OSStatus(eventNotHandledErr)
    }
    let controller = Unmanaged<HotKeyController>.fromOpaque(userData).takeUnretainedValue()
    guard id.signature == HotKeyController.signature, id.id == controller.identifier else {
        return OSStatus(eventNotHandledErr)
    }
    MainActor.assumeIsolated {
        controller.pressed()
    }
    return noErr
}
