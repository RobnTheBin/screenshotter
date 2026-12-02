import AppKit
import Quartz
import SwiftUI
import ScreenshotterCore

/// Custom borderless panel that detects left-click, drag-right-to-dismiss, middle-click,
/// right-click, and hover without stealing focus from the active application.
@MainActor
private final class ThumbnailOverlayPanel: NSPanel {
    var onLeftClick: (() -> Void)?
    var onMiddleClick: (() -> Void)?
    var onRightClick: (() -> Void)?
    var onDragDelta: ((CGFloat) -> Void)?
    var onDragEnded: ((CGFloat) -> Void)?
    var onHoverChanged: ((Bool) -> Void)?

    private var mouseDownScreenPoint: CGPoint?
    private var isDraggingRight = false
    private var footerProtectedHeight: CGFloat = 48

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .otherMouseDown:
            if event.buttonNumber == 2 {
                onMiddleClick?()
                return
            }
        case .rightMouseDown:
            onRightClick?()
            return
        case .leftMouseDown:
            let local = event.locationInWindow
            // Let SwiftUI handle clicks on the footer action buttons and top-right close button.
            if local.y <= footerProtectedHeight + 8 ||
                (local.x >= frame.width - 42 && local.y >= frame.height - 42) {
                mouseDownScreenPoint = nil
                super.sendEvent(event)
                return
            }
            mouseDownScreenPoint = NSEvent.mouseLocation
            isDraggingRight = false
            return
        case .leftMouseDragged:
            if let start = mouseDownScreenPoint {
                let current = NSEvent.mouseLocation
                let dx = current.x - start.x
                if dx > 5 {
                    isDraggingRight = true
                    onDragDelta?(dx)
                } else if isDraggingRight {
                    onDragDelta?(max(0, dx))
                }
                return
            }
        case .leftMouseUp:
            if let start = mouseDownScreenPoint {
                let current = NSEvent.mouseLocation
                let dx = current.x - start.x
                let totalDist = hypot(dx, current.y - start.y)
                mouseDownScreenPoint = nil
                if isDraggingRight {
                    isDraggingRight = false
                    onDragEnded?(dx)
                } else if totalDist < 7 {
                    onLeftClick?()
                }
                return
            }
        default:
            break
        }
        super.sendEvent(event)
    }
}

@MainActor
private final class HoverTrackingContainerView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    private var trackingRef: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingRef {
            removeTrackingArea(trackingRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }
}

@MainActor
private final class QuickLookHelper: NSObject, @preconcurrency QLPreviewPanelDataSource {
    private var currentURL: URL?

    func preview(url: URL) {
        currentURL = url
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        currentURL == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        currentURL as NSURL?
    }
}

@MainActor
private final class ThumbnailEntry {
    let model: ThumbnailCardModel
    let panel: ThumbnailOverlayPanel
    var anchoredOrigin: CGPoint = .zero
    var remainingSeconds: Double
    let totalSeconds: Double
    var isDismissing: Bool = false

    init(model: ThumbnailCardModel, panel: ThumbnailOverlayPanel, duration: Double) {
        self.model = model
        self.panel = panel
        self.remainingSeconds = duration
        self.totalSeconds = max(1.0, duration)
    }
}

@MainActor
public final class ThumbnailStackManager {
    private let settingsStore: SettingsStore
    private let quickLook = QuickLookHelper()
    private var entries: [ThumbnailEntry] = []
    private var tickTimer: Timer?
    nonisolated(unsafe) private var appSwitchObserver: NSObjectProtocol?

    public var onCopyItem: ((CaptureItem) -> Void)?
    public var onDeleteItem: ((CaptureItem) -> Void)?

    public init(settingsStore: SettingsStore) {
        self.settingsStore = settingsStore
        installAppSwitchObserver()
    }

    deinit {
        if let appSwitchObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appSwitchObserver)
        }
    }

    public func present(item: CaptureItem, previewImage: NSImage? = nil) {
        let settings = settingsStore.data
        guard settings.showThumbnailOverlay else { return }

        let model = ThumbnailCardModel(item: item, initialImage: previewImage)
        let cardView = ThumbnailCardView(
            model: model,
            size: settings.thumbnailSize,
            showTimerBar: settings.thumbnailHideCondition.usesTimer,
            onActionButton: { [weak self] action in
                self?.performAction(action, on: item.id)
            },
            onDismiss: { [weak self] in
                self?.dismiss(id: item.id, slideRight: true)
            }
        )

        let hosting = NSHostingView(rootView: cardView)
        hosting.layoutSubtreeIfNeeded()
        let panelSize = hosting.fittingSize

        let container = HoverTrackingContainerView(frame: CGRect(origin: .zero, size: panelSize))
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)

        let panel = ThumbnailOverlayPanel(
            contentRect: CGRect(origin: .zero, size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.contentView = container

        let entry = ThumbnailEntry(
            model: model,
            panel: panel,
            duration: settings.thumbnailDurationSeconds
        )

        container.onHoverChanged = { [weak model] hovered in
            model?.isHovered = hovered
        }

        panel.onLeftClick = { [weak self] in
            guard let self else { return }
            self.performAction(self.settingsStore.data.thumbnailLeftClickAction, on: item.id)
        }
        panel.onMiddleClick = { [weak self] in
            guard let self else { return }
            self.performAction(self.settingsStore.data.thumbnailMiddleClickAction, on: item.id)
        }
        panel.onRightClick = { [weak self] in
            guard let self else { return }
            self.performAction(self.settingsStore.data.thumbnailRightClickAction, on: item.id)
        }

        panel.onDragDelta = { [weak entry] dx in
            guard let entry, !entry.isDismissing else { return }
            let clampedDx = max(0, dx)
            var frame = entry.panel.frame
            frame.origin.x = entry.anchoredOrigin.x + clampedDx
            entry.panel.setFrameOrigin(frame.origin)
            let fade = max(0.18, 1.0 - (clampedDx / 180.0))
            entry.panel.alphaValue = fade
        }

        panel.onDragEnded = { [weak self, weak entry] dx in
            guard let self, let entry, !entry.isDismissing else { return }
            if dx >= 64 {
                self.dismiss(id: item.id, slideRight: true)
            } else {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.22
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    entry.panel.animator().setFrameOrigin(entry.anchoredOrigin)
                    entry.panel.animator().alphaValue = 1.0
                }
            }
        }

        // Enforce maximum stacked thumbnails (evict oldest unpinned first)
        let maxCount = max(1, settings.maxStackedThumbnails)
        while entries.count >= maxCount {
            if let oldestUnpinned = entries.last(where: { !$0.model.isPinned }) {
                dismiss(id: oldestUnpinned.model.id, slideRight: false)
            } else if let oldest = entries.last {
                dismiss(id: oldest.model.id, slideRight: false)
            } else {
                break
            }
        }

        // Insert newest at index 0 (bottom-most in bottom corners, top-most in top corners)
        entries.insert(entry, at: 0)

        // Position offscreen slightly for smooth entrance animation
        layoutStack(animated: true, newlyInsertedID: item.id)
        ensureTickTimerRunning()
    }

    public func relayoutForSettingsChange() {
        if !settingsStore.data.showThumbnailOverlay {
            dismissAll()
            return
        }
        layoutStack(animated: true, newlyInsertedID: nil)
    }

    public func dismissAll() {
        let ids = entries.map { $0.model.id }
        for id in ids {
            dismiss(id: id, slideRight: true)
        }
    }

    public func dismiss(id: UUID, slideRight: Bool) {
        guard let index = entries.firstIndex(where: { $0.model.id == id }) else { return }
        let entry = entries.remove(at: index)
        guard !entry.isDismissing else { return }
        entry.isDismissing = true

        let panel = entry.panel
        let targetOrigin = CGPoint(
            x: panel.frame.origin.x + (slideRight ? 180 : 0),
            y: panel.frame.origin.y
        )

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.20
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrameOrigin(targetOrigin)
            panel.animator().alphaValue = 0.0
        }, completionHandler: {
            Task { @MainActor in
                panel.orderOut(nil)
                panel.close()
            }
        })

        layoutStack(animated: true, newlyInsertedID: nil)

        if entries.isEmpty {
            stopTickTimer()
        }
    }

    private func performAction(_ action: ThumbnailMouseAction, on id: UUID) {
        guard let entry = entries.first(where: { $0.model.id == id }) else { return }
        let item = entry.model.item

        switch action {
        case .revealInFinder:
            NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
            entry.model.flashToast("Revealed in Finder")
        case .openFile:
            NSWorkspace.shared.open(item.fileURL)
            entry.model.flashToast("Opened")
        case .copyToClipboard:
            onCopyItem?(item)
            entry.model.flashToast("Copied to Clipboard")
        case .copyFilePath:
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(item.fileURL.path, forType: .string)
            entry.model.flashToast("Path Copied")
        case .quickLook:
            quickLook.preview(url: item.fileURL)
        case .togglePin:
            entry.model.isPinned.toggle()
            entry.model.flashToast(entry.model.isPinned ? "Pinned" : "Unpinned")
            return // Never auto-dismiss when toggling pin
        case .dismiss:
            dismiss(id: id, slideRight: true)
            return
        case .moveToTrash:
            try? FileManager.default.trashItem(at: item.fileURL, resultingItemURL: nil)
            onDeleteItem?(item)
            dismiss(id: id, slideRight: true)
            return
        case .none:
            return
        }

        if settingsStore.data.dismissThumbnailAfterAction && !entry.model.isPinned {
            dismiss(id: id, slideRight: true)
        }
    }

    private func layoutStack(animated: Bool, newlyInsertedID: UUID?) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let corner = settingsStore.data.thumbnailCorner
        let margin: CGFloat = 14
        let spacing: CGFloat = 6

        var cursorY: CGFloat = corner.isBottom ? (visible.minY + margin) : (visible.maxY - margin)

        for entry in entries {
            let panelSize = entry.panel.frame.size
            let x: CGFloat = corner.isRight
                ? (visible.maxX - margin - panelSize.width)
                : (visible.minX + margin)

            let y: CGFloat
            if corner.isBottom {
                y = cursorY
                cursorY += panelSize.height + spacing
            } else {
                y = cursorY - panelSize.height
                cursorY -= (panelSize.height + spacing)
            }

            let targetOrigin = CGPoint(x: x.rounded(), y: y.rounded())
            entry.anchoredOrigin = targetOrigin

            if entry.model.id == newlyInsertedID {
                let startX = corner.isRight ? (targetOrigin.x + 64) : (targetOrigin.x - 64)
                entry.panel.setFrameOrigin(CGPoint(x: startX, y: targetOrigin.y))
                entry.panel.alphaValue = 0.0
                entry.panel.orderFrontRegardless()

                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.28
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    entry.panel.animator().setFrameOrigin(targetOrigin)
                    entry.panel.animator().alphaValue = 1.0
                }
            } else if animated {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.24
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    entry.panel.animator().setFrameOrigin(targetOrigin)
                }
            } else {
                entry.panel.setFrameOrigin(targetOrigin)
            }
        }
    }

    // MARK: - Auto-Hide Timers & App Switch Observer

    private func ensureTickTimerRunning() {
        guard tickTimer == nil else { return }
        tickTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleTick()
            }
        }
    }

    private func stopTickTimer() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    private func handleTick() {
        let condition = settingsStore.data.thumbnailHideCondition
        guard condition.usesTimer else { return }

        var toDismiss: [UUID] = []
        for entry in entries {
            if entry.model.isPinned || entry.model.isHovered || entry.isDismissing {
                continue
            }
            entry.remainingSeconds -= 0.1
            entry.model.remainingFraction = max(0, entry.remainingSeconds / entry.totalSeconds)
            if entry.remainingSeconds <= 0 {
                toDismiss.append(entry.model.id)
            }
        }

        for id in toDismiss {
            dismiss(id: id, slideRight: true)
        }
    }

    private func installAppSwitchObserver() {
        appSwitchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let activatedPID = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.settingsStore.data.thumbnailHideCondition.hidesOnAppSwitch else { return }
                if activatedPID == ProcessInfo.processInfo.processIdentifier {
                    return
                }
                let unpinnedIDs = self.entries.filter { !$0.model.isPinned }.map { $0.model.id }
                for id in unpinnedIDs {
                    self.dismiss(id: id, slideRight: true)
                }
            }
        }
    }
}
