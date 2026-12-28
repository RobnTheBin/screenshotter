import Carbon
import Foundation
import ScreenshotterCore

public enum HotkeyAction: UInt32, Sendable {
    case fullscreenCapture = 1
    case areaCapture = 2
    case screenRecording = 3
    case commentaryRecording = 4
}

@MainActor
public final class GlobalHotkeyManager {
    private static let signature: OSType = 0x53534854 // 'SSHT'
    private var hotKeyRefs: [HotkeyAction: EventHotKeyRef] = [:]
    private var eventHandlerRef: EventHandlerRef?
    private var onTrigger: ((HotkeyAction) -> Void)?

    public init() {}

    deinit {
        // Unregistering synchronously on deinit is safe because Carbon event handler refs
        // are owned exclusively by this instance.
    }

    public func start(
        fullscreen: HotkeyCombo,
        area: HotkeyCombo,
        recording: HotkeyCombo,
        commentary: HotkeyCombo,
        onTrigger: @escaping (HotkeyAction) -> Void
    ) {
        self.onTrigger = onTrigger
        installHandlerIfNeeded()
        updateShortcuts(fullscreen: fullscreen, area: area, recording: recording, commentary: commentary)
    }

    public func updateShortcuts(
        fullscreen: HotkeyCombo,
        area: HotkeyCombo,
        recording: HotkeyCombo,
        commentary: HotkeyCombo
    ) {
        unregisterAll()
        register(combo: fullscreen, action: .fullscreenCapture)
        register(combo: area, action: .areaCapture)
        register(combo: recording, action: .screenRecording)
        register(combo: commentary, action: .commentaryRecording)
    }

    public func stop() {
        unregisterAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
        onTrigger = nil
    }

    private func installHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let userData = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, eventRef, userData in
            guard let eventRef, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr, hotKeyID.signature == GlobalHotkeyManager.signature else {
                return OSStatus(eventNotHandledErr)
            }

            let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
            guard let action = HotkeyAction(rawValue: hotKeyID.id) else {
                return OSStatus(eventNotHandledErr)
            }
            Task { @MainActor in
                manager.onTrigger?(action)
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            userData,
            &eventHandlerRef
        )
    }

    private func register(combo: HotkeyCombo, action: HotkeyAction) {
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: action.rawValue)
        let status = RegisterEventHotKey(
            combo.keyCode,
            combo.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            hotKeyRefs[action] = ref
        }
    }

    private func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
    }
}
