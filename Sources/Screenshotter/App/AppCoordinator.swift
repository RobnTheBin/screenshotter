import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import ScreenshotterCore

@MainActor
public final class AppCoordinator: ObservableObject {
    public let settingsStore: SettingsStore
    public let captureService: ScreenCaptureService
    public let storageManager: CaptureStorageManager
    public let recordingEngine: RecordingEngine
    public let hotkeyManager: GlobalHotkeyManager
    public let areaOverlayController: AreaSelectionOverlayController
    public let recordingOverlayController: RecordingOverlayController
    public let fullScreenIndicator: FullScreenRecordingIndicator
    public let thumbnailManager: ThumbnailStackManager
    public let updater = AppUpdater()

    @Published public private(set) var recentCaptures: [CaptureItem] = []
    @Published public private(set) var hasScreenPermission: Bool = false
    @Published public private(set) var isRecording: Bool = false
    @Published public private(set) var activeBackgroundExports: Int = 0

    /// Closes the menu bar popover. Returns `true` if it was actually open.
    public var onDismissPopover: (() -> Bool)?
    public var onRecordingStateChanged: ((Bool) -> Void)?

    private var settingsWindow: NSWindow?
    /// Covers the async gap between requesting a recording and the engine reporting it as active.
    private var isStartingRecording = false

    public init() {
        self.settingsStore = SettingsStore()
        self.captureService = ScreenCaptureService()
        self.storageManager = CaptureStorageManager()
        self.recordingEngine = RecordingEngine(captureService: captureService, storageManager: storageManager)
        self.hotkeyManager = GlobalHotkeyManager()
        self.areaOverlayController = AreaSelectionOverlayController()
        self.recordingOverlayController = RecordingOverlayController()
        self.fullScreenIndicator = FullScreenRecordingIndicator()
        self.thumbnailManager = ThumbnailStackManager(settingsStore: settingsStore)

        self.hasScreenPermission = captureService.hasScreenRecordingPermission()
        storageManager.ensureBaseFolderExists(at: settingsStore.saveFolderURL)

        configureBindings()
        captureService.prewarm()
    }

    private func configureBindings() {
        updater.isBusy = { [weak self] in
            guard let self else { return false }
            return self.isRecording
                || self.isStartingRecording
                || self.activeBackgroundExports > 0
                || self.areaOverlayController.isActive
        }

        settingsStore.onSettingsChanged = { [weak self] newData in
            guard let self else { return }
            self.hotkeyManager.updateShortcuts(
                fullscreen: newData.fullscreenShortcut,
                area: newData.areaShortcut,
                recording: newData.recordingShortcut,
                commentary: newData.commentaryShortcut
            )
            self.thumbnailManager.relayoutForSettingsChange()
        }

        thumbnailManager.onCopyItem = { [weak self] item in
            self?.copyToClipboard(item)
        }

        thumbnailManager.onDeleteItem = { [weak self] item in
            self?.recentCaptures.removeAll { $0.id == item.id }
        }

        hotkeyManager.start(
            fullscreen: settingsStore.data.fullscreenShortcut,
            area: settingsStore.data.areaShortcut,
            recording: settingsStore.data.recordingShortcut,
            commentary: settingsStore.data.commentaryShortcut
        ) { [weak self] action in
            switch action {
            case .fullscreenCapture:
                self?.triggerFullScreenCapture()
            case .areaCapture:
                self?.triggerAreaCapture()
            case .screenRecording:
                self?.toggleScreenRecording()
            case .commentaryRecording:
                self?.toggleCommentaryRecording()
            }
        }
    }

    public func refreshPermissionState() {
        hasScreenPermission = captureService.hasScreenRecordingPermission()
        if hasScreenPermission {
            captureService.prewarm()
        }
    }

    public func requestScreenPermissionAndOpenSettings() {
        _ = captureService.requestScreenRecordingPermission()
        refreshPermissionState()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Capture Entry Points

    public func triggerFullScreenCapture() {
        let popoverWasShown = onDismissPopover?() ?? false

        guard recordingEngine.state == .idle else {
            NSSound.beep()
            return
        }

        if areaOverlayController.isActive {
            areaOverlayController.dismiss()
        }

        let targetScreen = NSScreen.screenUnderMouse

        Task { @MainActor in
            // Brief delay so popover closes cleanly before capturing
            if popoverWasShown {
                try? await Task.sleep(for: .milliseconds(90))
            }
            do {
                let image = try await captureService.captureDisplay(targetScreen, showsCursor: false)
                refreshPermissionState()
                let item = try storageManager.savePNG(
                    image: image,
                    baseFolder: settingsStore.saveFolderURL,
                    date: Date(),
                    format: settingsStore.data.monthFolderFormat
                )
                handleCompletedCapture(item: item, previewCGImage: image)
            } catch {
                handleCaptureError(error)
            }
        }
    }

    public func triggerAreaCapture() {
        let popoverWasShown = onDismissPopover?() ?? false

        guard recordingEngine.state == .idle, !isStartingRecording else {
            NSSound.beep()
            return
        }

        if areaOverlayController.isActive {
            areaOverlayController.dismiss()
            return
        }

        let targetScreen = NSScreen.screenUnderMouse

        Task { @MainActor [weak self] in
            // Only wait when the popover was open, so it is gone before we grab the backdrop.
            if popoverWasShown {
                try? await Task.sleep(for: .milliseconds(90))
            }
            guard let self else { return }
            do {
                let backdrop = try await self.captureService.captureDisplay(targetScreen, showsCursor: false)
                self.refreshPermissionState()
                // A recording may have been started while the backdrop was being captured.
                guard self.recordingEngine.state == .idle, !self.isStartingRecording else { return }

                self.areaOverlayController.present(on: targetScreen, backdropImage: backdrop) { [weak self] outcome in
                    guard let self else { return }
                    switch outcome {
                    case .screenshot(let renderedImage):
                        do {
                            let item = try self.storageManager.savePNG(
                                image: renderedImage,
                                baseFolder: self.settingsStore.saveFolderURL,
                                date: Date(),
                                format: self.settingsStore.data.monthFolderFormat
                            )
                            self.handleCompletedCapture(item: item, previewCGImage: renderedImage)
                        } catch {
                            self.handleCaptureError(error)
                        }

                    case .startRecording(let mode, let rect):
                        self.startRecording(mode: mode, screen: targetScreen, area: rect)

                    case .cancelled:
                        break
                    }
                }
            } catch {
                self.handleCaptureError(error)
            }
        }
    }

    // MARK: - Live GIF / Video Recording Flow

    /// Finishes the active recording, or starts a video of the area drawn in the area tool,
    /// or of the whole active screen when there is no drawn area.
    public func toggleScreenRecording() {
        toggleRecording(withCommentary: false)
    }

    /// Finishes the active recording, or records the whole active screen with system sound and the microphone.
    public func toggleCommentaryRecording() {
        toggleRecording(withCommentary: true)
    }

    private func toggleRecording(withCommentary: Bool) {
        let popoverWasShown = onDismissPopover?() ?? false

        switch recordingEngine.state {
        case .recording, .paused:
            finishActiveRecording()
            return
        case .finalizing:
            return
        case .idle:
            break
        }

        if areaOverlayController.isActive {
            if !withCommentary, areaOverlayController.recordSelection() { return }
            areaOverlayController.dismiss()
        }
        startRecording(
            mode: .video,
            screen: .screenUnderMouse,
            area: nil,
            withCommentary: withCommentary,
            delay: popoverWasShown ? .milliseconds(90) : .zero
        )
    }

    /// Records `area` of the screen, or all of it when `area` is `nil`.
    private func startRecording(
        mode: RecordingMode,
        screen: NSScreen,
        area: CGRect?,
        withCommentary: Bool = false,
        delay: Duration = .zero
    ) {
        guard !isStartingRecording else { return }
        isStartingRecording = true

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isStartingRecording = false }
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            let rect = area ?? CGRect(origin: .zero, size: screen.frame.size)
            do {
                if withCommentary {
                    try await MicrophoneCapture.ensureAvailable()
                }
                if area == nil {
                    // Shown first so our app is listed, and thus excluded, when the engine builds its filter.
                    await self.fullScreenIndicator.show(on: screen)
                }
                try await self.recordingEngine.startRecording(
                    mode: mode,
                    screen: screen,
                    selectionRect: rect,
                    withCommentary: withCommentary,
                    settings: self.settingsStore.data
                )
                self.isRecording = true
                self.onRecordingStateChanged?(true)
                guard area != nil else { return }

                self.recordingOverlayController.show(
                    mode: mode,
                    screen: screen,
                    selectionRect: rect,
                    engine: self.recordingEngine,
                    onTogglePause: { [weak self] in
                        self?.recordingEngine.togglePause()
                    },
                    onFinish: { [weak self] in
                        self?.finishActiveRecording()
                    },
                    onCancel: { [weak self] in
                        self?.cancelActiveRecording()
                    }
                )
            } catch {
                self.isRecording = false
                self.onRecordingStateChanged?(false)
                self.recordingOverlayController.dismiss()
                self.fullScreenIndicator.dismiss()
                self.handleCaptureError(error)
            }
        }
    }

    public func finishActiveRecording() {
        switch recordingEngine.state {
        case .recording, .paused:
            break
        case .idle, .finalizing:
            return
        }

        recordingOverlayController.dismiss()
        fullScreenIndicator.dismiss()
        isRecording = false
        onRecordingStateChanged?(false)

        let pendingExport: PendingRecordingExport
        do {
            pendingExport = try recordingEngine.detachForBackgroundFinalization()
        } catch {
            handleCaptureError(error)
            return
        }

        activeBackgroundExports += 1
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let item = try await pendingExport.finish()
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.activeBackgroundExports = max(0, self.activeBackgroundExports - 1)
                    self.handleCompletedCapture(item: item, previewCGImage: nil)
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.activeBackgroundExports = max(0, self.activeBackgroundExports - 1)
                    self.handleCaptureError(error)
                }
            }
        }
    }

    public func cancelActiveRecording() {
        recordingOverlayController.dismiss()
        fullScreenIndicator.dismiss()
        isRecording = false
        onRecordingStateChanged?(false)

        guard let cleanup = recordingEngine.detachForBackgroundCancellation() else {
            return
        }
        Task.detached(priority: .utility) {
            await cleanup()
        }
    }

    // MARK: - Post-Capture Actions

    private func handleCompletedCapture(item: CaptureItem, previewCGImage: CGImage?) {
        recentCaptures.insert(item, at: 0)
        if recentCaptures.count > 40 {
            recentCaptures.removeLast(recentCaptures.count - 40)
        }

        if settingsStore.data.playCaptureSound {
            playShutterSound()
        }

        if settingsStore.data.copyToClipboard {
            copyToClipboard(item, cgImage: previewCGImage)
        }

        let previewImage: NSImage? = previewCGImage.map {
            NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height))
        }
        thumbnailManager.present(item: item, previewImage: previewImage)
    }

    public func copyToClipboard(_ item: CaptureItem, cgImage: CGImage? = nil) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        switch item.kind {
        case .screenshot:
            let pbItem = NSPasteboardItem()
            if let data = try? Data(contentsOf: item.fileURL) {
                pbItem.setData(data, forType: .png)
            } else if let cgImage {
                let rep = NSBitmapImageRep(cgImage: cgImage)
                if let png = rep.representation(using: .png, properties: [:]) {
                    pbItem.setData(png, forType: .png)
                }
            }
            pbItem.setString(item.fileURL.absoluteString, forType: .fileURL)
            pasteboard.writeObjects([pbItem])

        case .gif:
            if item.fileURL.pathExtension.lowercased() == "heics" {
                pasteboard.writeObjects([item.fileURL as NSURL])
            } else {
                let pbItem = NSPasteboardItem()
                pbItem.setString(item.fileURL.absoluteString, forType: .fileURL)
                if let data = try? Data(contentsOf: item.fileURL) {
                    pbItem.setData(data, forType: NSPasteboard.PasteboardType(UTType.gif.identifier))
                }
                pasteboard.writeObjects([pbItem])
            }

        case .video:
            pasteboard.writeObjects([item.fileURL as NSURL])
        }
    }

    public func revealInFinder(_ item: CaptureItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
    }

    public func openCapture(_ item: CaptureItem) {
        NSWorkspace.shared.open(item.fileURL)
    }

    public func openSaveFolder() {
        let url = settingsStore.saveFolderURL
        storageManager.ensureBaseFolderExists(at: url)
        NSWorkspace.shared.open(url)
    }

    public func checkForUpdates() {
        _ = onDismissPopover?()
        updater.checkForUpdates()
    }

    public func clearRecentList() {
        recentCaptures.removeAll()
    }

    public func openSettings() {
        _ = onDismissPopover?()
        refreshPermissionState()

        if let existing = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let settingsView = SettingsView(
            settingsStore: settingsStore,
            updater: updater,
            hasScreenPermission: { [weak self] in
                self?.captureService.hasScreenRecordingPermission() ?? false
            },
            onRequestPermission: { [weak self] in
                self?.requestScreenPermissionAndOpenSettings()
            },
            onOpenSaveFolder: { [weak self] in
                self?.openSaveFolder()
            }
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 500),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Screenshotter Settings"
        window.titlebarAppearsTransparent = false
        window.center()
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: settingsView)

        self.settingsWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func playShutterSound() {
        let systemCapturePath = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
        if FileManager.default.fileExists(atPath: systemCapturePath),
           let sound = NSSound(contentsOfFile: systemCapturePath, byReference: true) {
            sound.volume = 0.55
            sound.play()
        } else {
            NSSound(named: "Tink")?.play()
        }
    }

    private func handleCaptureError(_ error: Error) {
        refreshPermissionState()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Screenshotter"
        alert.informativeText = error.localizedDescription

        if case ScreenCaptureError.permissionDenied = error {
            alert.addButton(withTitle: "Open System Settings")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn {
                requestScreenPermissionAndOpenSettings()
            }
        } else if case MicrophoneError.permissionDenied = error {
            alert.addButton(withTitle: "Open System Settings")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                NSWorkspace.shared.open(url)
            }
        } else {
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }
}
