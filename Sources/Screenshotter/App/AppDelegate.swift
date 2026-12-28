import AppKit
import Combine
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var coordinator: AppCoordinator?
    private var updateDot: NSView?
    private var updateObserver: AnyCancellable?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        LeftoverIndicatorProcesses.terminateAfterUpdate()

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

        updateObserver = coordinator.updater.$availableVersion.sink { [weak self] version in
            self?.updateDot?.isHidden = version == nil
            self?.statusItem?.button?.toolTip = version.map { "Screenshotter – version \($0) available" } ?? "Screenshotter"
        }
        coordinator.updater.start()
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
            addUpdateDot(to: button)
        }
        self.statusItem = item
    }

    private func addUpdateDot(to button: NSStatusBarButton) {
        let size: CGFloat = 6
        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.systemBlue.cgColor
        dot.layer?.cornerRadius = size / 2
        dot.isHidden = true
        dot.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(dot)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: size),
            dot.heightAnchor.constraint(equalToConstant: size),
            dot.centerXAnchor.constraint(equalTo: button.centerXAnchor, constant: 8),
            dot.centerYAnchor.constraint(equalTo: button.centerYAnchor, constant: -6)
        ])
        updateDot = dot
    }

    private func setupPopover(coordinator: AppCoordinator) {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSHostingController(
            rootView: MenuBarPopoverView(
                coordinator: coordinator,
                settingsStore: coordinator.settingsStore,
                updater: coordinator.updater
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

        if !coordinator.isRecording {
            let commentaryItem = NSMenuItem(
                title: "Record Full Screen with Commentary (\(coordinator.settingsStore.data.commentaryShortcut.displayString))",
                action: #selector(menuToggleCommentaryRecording),
                keyEquivalent: ""
            )
            commentaryItem.target = self
            menu.addItem(commentaryItem)
        }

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

        if coordinator.updater.isEnabled {
            let updateItem = NSMenuItem(
                title: coordinator.updater.availableVersion.map { "Update to \($0)…" } ?? "Check for Updates…",
                action: #selector(menuCheckForUpdates),
                keyEquivalent: ""
            )
            updateItem.target = self
            menu.addItem(updateItem)
        }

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

    @objc private func menuToggleCommentaryRecording() {
        coordinator?.toggleCommentaryRecording()
    }

    @objc private func menuOpenFolder() {
        coordinator?.openSaveFolder()
    }

    @objc private func menuOpenSettings() {
        coordinator?.openSettings()
    }

    @objc private func menuCheckForUpdates() {
        coordinator?.checkForUpdates()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
}
