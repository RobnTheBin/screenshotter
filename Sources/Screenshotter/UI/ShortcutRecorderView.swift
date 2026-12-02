import AppKit
import SwiftUI
import ScreenshotterCore

@MainActor
private final class ShortcutRecorderModel: ObservableObject {
    @Published var isRecording = false
    private var eventMonitor: Any?

    func toggle(onCaptured: @escaping (HotkeyCombo) -> Void) {
        if isRecording {
            stopRecording()
        } else {
            startRecording(onCaptured: onCaptured)
        }
    }

    func startRecording(onCaptured: @escaping (HotkeyCombo) -> Void) {
        stopRecording()
        isRecording = true
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 {
                self.stopRecording()
                return nil
            }

            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            var carbonMods: UInt32 = 0
            if flags.contains(.command) { carbonMods |= HotkeyCombo.cmdMask }
            if flags.contains(.shift) { carbonMods |= HotkeyCombo.shiftMask }
            if flags.contains(.option) { carbonMods |= HotkeyCombo.optionMask }
            if flags.contains(.control) { carbonMods |= HotkeyCombo.controlMask }

            guard carbonMods != 0 else {
                NSSound.beep()
                return nil
            }

            onCaptured(HotkeyCombo(keyCode: UInt32(event.keyCode), modifiers: carbonMods))
            self.stopRecording()
            return nil
        }
    }

    func stopRecording() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        isRecording = false
    }
}

public struct ShortcutRecorderView: View {
    let title: String
    @Binding var shortcut: HotkeyCombo
    let defaultShortcut: HotkeyCombo

    @StateObject private var recorder = ShortcutRecorderModel()

    public init(title: String, shortcut: Binding<HotkeyCombo>, defaultShortcut: HotkeyCombo) {
        self.title = title
        self._shortcut = shortcut
        self.defaultShortcut = defaultShortcut
    }

    public var body: some View {
        HStack {
            Text(title)
            Spacer()

            Button {
                recorder.toggle { combo in
                    shortcut = combo
                }
            } label: {
                Text(recorder.isRecording ? "Press shortcut…" : shortcut.displayString)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(recorder.isRecording ? Color.accentColor : Color.primary)
                    .frame(minWidth: 112)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(recorder.isRecording ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.07))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(
                                recorder.isRecording ? Color.accentColor : Color.primary.opacity(0.14),
                                lineWidth: 1
                            )
                    )
            }
            .buttonStyle(.plain)

            if shortcut != defaultShortcut {
                Button {
                    recorder.stopRecording()
                    shortcut = defaultShortcut
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Reset to default (\(defaultShortcut.displayString))")
            }
        }
        .onDisappear {
            recorder.stopRecording()
        }
    }
}
