import AppKit
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var coordinator: AppCoordinator?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let coordinator = AppCoordinator()
        self.coordinator = coordinator

        setupStatusItem(coordinator: coordinator)
        setupPopover(coordinator: coordinator)

        coordinator.onDismissPopover = { [weak self] in
            guard let popover = self?.popover, popover.isShown else { return false }
            popover.performClose(nil)
            return true
        }

        coordinator.onRecordingStateChanged = { [weak self] recording in
            self?.updateStatusIcon(isRecording: recording)
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        coordinator?.recordingOverlayController.dismiss()
        coordinator?.fullScreenIndicator.dismissBeforeQuitting()
        coordinator?.hotkeyManager.stop()
    }

    private func setupStatusItem(coordinator: AppCoordinator) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = makeStatusBarIcon(isRecording: false)
            button.target = self
            button.action = #selector(handleStatusBarClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Screenshotter"
        }
        self.statusItem = item
    }

    private func setupPopover(coordinator: AppCoordinator) {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSHostingController(
            rootView: MenuBarPopoverView(
                coordinator: coordinator,
                settingsStore: coordinator.settingsStore
            )
        )
        self.popover = popover
    }

    private func updateStatusIcon(isRecording: Bool) {
        statusItem?.button?.image = makeStatusBarIcon(isRecording: isRecording)
    }

    private func makeStatusBarIcon(isRecording: Bool) -> NSImage? {
        let symbolName = isRecording ? "record.circle.fill" : "camera.viewfinder"
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Screenshotter")?
            .withSymbolConfiguration(config)
        image?.isTemplate = !isRecording
        return image
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover(relativeTo: sender)
            return
        }

        if event.type == .rightMouseUp {
            showContextMenu(from: sender)
        } else {
            togglePopover(relativeTo: sender)
        }
    }

    private func togglePopover(relativeTo button: NSStatusBarButton) {
        guard let popover else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            coordinator?.refreshPermissionState()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func showContextMenu(from button: NSStatusBarButton) {
        guard let coordinator else { return }
        popover?.performClose(nil)

        let menu = NSMenu()

        let fullItem = NSMenuItem(
            title: "Capture Full Screen (\(coordinator.settingsStore.data.fullscreenShortcut.displayString))",
            action: #selector(menuCaptureFullScreen),
            keyEquivalent: ""
        )
        fullItem.target = self
        menu.addItem(fullItem)

        let areaItem = NSMenuItem(
            title: "Capture Area / GIF / Video (\(coordinator.settingsStore.data.areaShortcut.displayString))",
            action: #selector(menuCaptureArea),
            keyEquivalent: ""
        )
        areaItem.target = self
        menu.addItem(areaItem)

        let recordTitle = coordinator.isRecording ? "Finish Recording" : "Record Full Screen"
        let recordItem = NSMenuItem(
            title: "\(recordTitle) (\(coordinator.settingsStore.data.recordingShortcut.displayString))",
            action: #selector(menuToggleRecording),
            keyEquivalent: ""
        )
        recordItem.target = self
        menu.addItem(recordItem)

        menu.addItem(.separator())

        let folderItem = NSMenuItem(
            title: "Open Captures Folder",
            action: #selector(menuOpenFolder),
            keyEquivalent: ""
        )
        folderItem.target = self
        menu.addItem(folderItem)

        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(menuOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit Screenshotter",
            action: #selector(menuQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
        button.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func menuCaptureFullScreen() {
        coordinator?.triggerFullScreenCapture()
    }

    @objc private func menuCaptureArea() {
        coordinator?.triggerAreaCapture()
    }

    @objc private func menuToggleRecording() {
        coordinator?.toggleScreenRecording()
    }

    @objc private func menuOpenFolder() {
        coordinator?.openSaveFolder()
    }

    @objc private func menuOpenSettings() {
        coordinator?.openSettings()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
}
