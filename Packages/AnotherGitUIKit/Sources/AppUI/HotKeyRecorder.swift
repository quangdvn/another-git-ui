import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Click, then press a shortcut. Esc cancels; Delete removes the shortcut.
struct HotKeyRecorder: View {
    let controller: HotKeyController
    @State private var isRecording = false
    @State private var needsModifier = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button(label, action: toggleRecording)
                .buttonStyle(RecorderStyle(isRecording: isRecording, isEmpty: controller.hotKey == nil))
                .accessibilityLabel(controller.hotKey.map { "Shortcut \($0.display)" } ?? "No shortcut")
                .accessibilityHint(isRecording ? "Press the new shortcut, or Escape to cancel" : "Records a new shortcut")
            if controller.hotKey != nil, !isRecording {
                Button {
                    controller.set(nil)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.textTertiary)
                }
                .buttonStyle(.plain)
                .help("Remove the shortcut")
                .accessibilityLabel("Remove the shortcut")
            }
        }
        .onDisappear(perform: stopRecording)
    }

    private var label: String {
        if isRecording {
            return needsModifier ? "Add ⌘, ⌥ or ⌃" : "Type a shortcut…"
        }
        return controller.hotKey?.display ?? "Record Shortcut"
    }

    private func toggleRecording() {
        if isRecording {
            stopRecording()
            return
        }
        isRecording = true
        needsModifier = false
        controller.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { record(event) }
            return nil
        }
    }

    private func record(_ event: NSEvent) {
        let plain = event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift])
        if plain, Int(event.keyCode) == kVK_Escape {
            stopRecording()
        } else if plain, [kVK_Delete, kVK_ForwardDelete].contains(Int(event.keyCode)) {
            controller.set(nil)
            stopRecording()
        } else if let hotKey = HotKey(event: event) {
            controller.set(hotKey)
            stopRecording()
        } else {
            needsModifier = true
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        if isRecording {
            isRecording = false
            controller.resume()
        }
    }
}

/// A sunken capsule, outlined in the accent while it listens.
private struct RecorderStyle: ButtonStyle {
    let isRecording: Bool
    let isEmpty: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(isEmpty || isRecording ? .regular : .medium))
            .foregroundStyle(isRecording ? Theme.accentStrong : isEmpty ? Theme.textTertiary : Theme.text)
            .frame(minWidth: 150)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(configuration.isPressed ? Theme.border : Theme.sunken, in: .capsule)
            .overlay {
                Capsule().strokeBorder(isRecording ? Theme.accent : Theme.border, lineWidth: 1)
            }
            .contentShape(.capsule)
    }
}
