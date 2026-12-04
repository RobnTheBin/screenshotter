import AppKit
import Carbon
import SwiftUI
import ScreenshotterCore

private enum RecordingHoverAction: UInt32 {
    case togglePauseModeKey = 1
    case togglePauseSpace = 2
    case togglePauseP = 3
    case finishReturn = 4
    case finishKeypadEnter = 5
    case cancelEscape = 6
}

@MainActor
private final class RecordingHoverHotkeyController {
    private static let signature: OSType = 0x52454348 // 'RECH'

    private let mode: RecordingMode
    private let onAction: (RecordingHoverAction) -> Void
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var eventHandlerRef: EventHandlerRef?
    private var isActive = false

    init(mode: RecordingMode, onAction: @escaping (RecordingHoverAction) -> Void) {
        self.mode = mode
        self.onAction = onAction
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if active {
            installHandlerIfNeeded()
            registerHotkeys()
        } else {
            unregisterHotkeys()
        }
    }

    func stop() {
        isActive = false
        unregisterHotkeys()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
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
            guard status == noErr, hotKeyID.signature == RecordingHoverHotkeyController.signature else {
                return OSStatus(eventNotHandledErr)
            }
            guard let action = RecordingHoverAction(rawValue: hotKeyID.id) else {
                return OSStatus(eventNotHandledErr)
            }
            let controller = Unmanaged<RecordingHoverHotkeyController>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor in
                controller.onAction(action)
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

    private func registerHotkeys() {
        unregisterHotkeys()
        let modeKeyCode: UInt32 = (mode == .gif) ? 5 : 9 // G or V
        let specs: [(keyCode: UInt32, action: RecordingHoverAction)] = [
            (modeKeyCode, .togglePauseModeKey),
            (49, .togglePauseSpace),
            (35, .togglePauseP),
            (36, .finishReturn),
            (76, .finishKeypadEnter),
            (53, .cancelEscape)
        ]
        for spec in specs {
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: spec.action.rawValue)
            let status = RegisterEventHotKey(
                spec.keyCode,
                0,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                hotKeyRefs.append(ref)
            }
        }
    }

    private func unregisterHotkeys() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
    }
}

private final class RecordingBorderView: NSView {
    var captureRect: CGRect = .zero {
        didSet { needsDisplay = true }
    }
    var isPaused: Bool = false {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)

        // Subtle dark scrim outside the recording rectangle
        ctx.saveGState()
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.22).cgColor)
        let scrimPath = CGMutablePath()
        scrimPath.addRect(bounds)
        scrimPath.addRect(captureRect)
        ctx.addPath(scrimPath)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()

        // Crisp recording frame right outside the capture region
        let borderRect = captureRect.insetBy(dx: -2, dy: -2)
        let accentColor = isPaused ? NSColor.systemOrange : NSColor.systemRed
        ctx.saveGState()
        ctx.setStrokeColor(accentColor.cgColor)
        ctx.setLineWidth(2.5)
        if isPaused {
            ctx.setLineDash(phase: 0, lengths: [8, 5])
        }
        ctx.stroke(borderRect)
        ctx.restoreGState()
    }
}

@MainActor
private final class RecordingHUDHoverContainerView: NSView {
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
private final class RecordingHUDPanel: NSPanel {
    var onRightClick: (() -> Void)?
    var interactiveButtonsFrameProvider: (() -> CGRect)?

    private var isDraggingWindow = false
    private var dragStartMouseLocation: CGPoint = .zero
    private var dragStartWindowOrigin: CGPoint = .zero

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func orderOut(_ sender: Any?) {
        if isDraggingWindow {
            isDraggingWindow = false
            NSCursor.arrow.set()
        }
        super.orderOut(sender)
    }

    override func close() {
        if isDraggingWindow {
            isDraggingWindow = false
            NSCursor.arrow.set()
        }
        super.close()
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?()
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            let topLeftPt = CGPoint(x: event.locationInWindow.x, y: frame.height - event.locationInWindow.y)
            let btnRect = interactiveButtonsFrameProvider?() ?? .zero
            let hitButtons = btnRect.isEmpty ? (topLeftPt.y <= 64 && topLeftPt.x >= 165) : btnRect.insetBy(dx: -3, dy: -3).contains(topLeftPt)
            if hitButtons {
                isDraggingWindow = false
                super.sendEvent(event)
                return
            }
            isDraggingWindow = true
            dragStartMouseLocation = NSEvent.mouseLocation
            dragStartWindowOrigin = frame.origin
            NSCursor.closedHand.set()
            return

        case .leftMouseDragged:
            if isDraggingWindow {
                let current = NSEvent.mouseLocation
                let dx = current.x - dragStartMouseLocation.x
                let dy = current.y - dragStartMouseLocation.y
                setFrameOrigin(CGPoint(
                    x: (dragStartWindowOrigin.x + dx).rounded(),
                    y: (dragStartWindowOrigin.y + dy).rounded()
                ))
                NSCursor.closedHand.set()
                return
            }
            super.sendEvent(event)

        case .leftMouseUp:
            if isDraggingWindow {
                isDraggingWindow = false
                NSCursor.arrow.set()
                return
            }
            super.sendEvent(event)

        default:
            super.sendEvent(event)
        }
    }
}

@MainActor
private final class RecordingHUDModel: ObservableObject {
    @Published var isHovered: Bool = false
    var interactiveButtonsFrame: CGRect = .zero
}

private struct RecordingHUDView: View {
    @ObservedObject var engine: RecordingEngine
    @ObservedObject var hudModel: RecordingHUDModel
    let mode: RecordingMode
    let onTogglePause: () -> Void
    let onFinish: () -> Void
    let onCancel: () -> Void

    private var isPaused: Bool {
        if case .paused = engine.state { return true }
        return false
    }

    private var isFinalizing: Bool {
        if case .finalizing = engine.state { return true }
        return false
    }

    private var keyHint: String {
        mode == .gif ? "G" : "V"
    }

    private var formattedTimer: String {
        let total = max(0, Int(engine.elapsedSeconds))
        let mins = total / 60
        let secs = total % 60
        let tenths = Int((engine.elapsedSeconds - floor(engine.elapsedSeconds)) * 10)
        return String(format: "%d:%02d.%d", mins, secs, tenths)
    }

    var body: some View {
        VStack(alignment: .center, spacing: 0) {
            Capsule()
                .fill(Color.primary.opacity(0.24))
                .frame(width: 36, height: 4)
                .padding(.bottom, 8)

            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(isPaused ? Color.orange : Color.red)
                        .frame(width: 9, height: 9)
                        .shadow(color: (isPaused ? Color.orange : Color.red).opacity(0.65), radius: 4)

                    ZStack(alignment: .leading) {
                        Text("PAUSED")
                            .hidden()
                        Text(isFinalizing ? "SAVING \(mode.displayName)…" : (isPaused ? "PAUSED" : mode.displayName.uppercased()))
                    }
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(isPaused ? Color.orange : Color.primary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                    Text(formattedTimer)
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: 58, alignment: .leading)
                }

                Rectangle()
                    .fill(Color.primary.opacity(0.16))
                    .frame(width: 1, height: 18)

                HStack(spacing: 8) {
                    Button(action: onTogglePause) {
                        HStack(spacing: 4) {
                            Image(systemName: isPaused ? "play.fill" : "pause.fill")
                                .font(.system(size: 10.5, weight: .bold))
                            ZStack {
                                Text("Resume")
                                    .hidden()
                                Text(isPaused ? "Resume" : "Pause")
                            }
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            Text(keyHint)
                                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 3.5))
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isFinalizing)

                    Button(action: onFinish) {
                        HStack(spacing: 4) {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 10, weight: .bold))
                            Text("Finish")
                                .font(.system(size: 11.5, weight: .semibold))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            Text("↵")
                                .font(.system(size: 10, weight: .bold))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 3.5))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isFinalizing)
                    .help("Finalize Recording (Enter or Right-Click here)")

                    Button(action: onCancel) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .background(Color.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isFinalizing)
                    .help("Cancel Recording (Esc while hovered)")
                }
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear {
                                hudModel.interactiveButtonsFrame = geo.frame(in: .named("recordingHUD"))
                            }
                            .onChange(of: geo.frame(in: .named("recordingHUD"))) { _, newFrame in
                                hudModel.interactiveButtonsFrame = newFrame
                            }
                    }
                )
            }

            Spacer(minLength: 16)

            // Centered hover-activated shortcut indicator at the bottom of the pad
            HStack(spacing: 5) {
                Circle()
                    .fill(hudModel.isHovered ? Color.green : Color.secondary.opacity(0.65))
                    .frame(width: 6, height: 6)
                ZStack {
                    Text("Hover here for shortcuts")
                        .opacity(hudModel.isHovered ? 0 : 1)
                    Text("Keys Active")
                        .opacity(hudModel.isHovered ? 1 : 0)
                }
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(hudModel.isHovered ? Color.primary : Color.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                (hudModel.isHovered ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.07)),
                in: Capsule()
            )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(height: 280)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    hudModel.isHovered ? Color.accentColor.opacity(0.75) : Color.white.opacity(0.24),
                    lineWidth: hudModel.isHovered ? 1.5 : 0.75
                )
        )
        .animation(.easeInOut(duration: 0.15), value: hudModel.isHovered)
        .fixedSize(horizontal: true, vertical: false)
        .coordinateSpace(name: "recordingHUD")
    }
}

@MainActor
public final class RecordingOverlayController {
    private var borderWindow: NSWindow?
    private var borderView: RecordingBorderView?
    private var hudPanel: RecordingHUDPanel?
    private var hudModel: RecordingHUDModel?
    private var hoverHotkeys: RecordingHoverHotkeyController?
    private var hoverSyncTimer: Timer?

    private var activeMode: RecordingMode?
    private var activeScreen: NSScreen?
    private var activeTopLeftRect: CGRect = .zero

    public init() {}

    public func show(
        mode: RecordingMode,
        screen: NSScreen,
        selectionRect: CGRect,
        engine: RecordingEngine,
        onTogglePause: @escaping () -> Void,
        onFinish: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        dismiss()

        self.activeMode = mode
        self.activeScreen = screen
        self.activeTopLeftRect = selectionRect

        // 1. Click-through border overlay across the target screen
        let border = NSWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        border.setFrame(screen.frame, display: true)
        border.isOpaque = false
        border.backgroundColor = .clear
        border.hasShadow = false
        border.animationBehavior = .none
        border.level = .floating
        border.ignoresMouseEvents = true
        border.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        border.isReleasedWhenClosed = false

        let bView = RecordingBorderView(frame: CGRect(origin: .zero, size: screen.frame.size))
        bView.captureRect = selectionRect
        border.contentView = bView
        border.orderFrontRegardless()

        self.borderWindow = border
        self.borderView = bView

        // 2. Apple Liquid Glass hover-activated shortcut pad outside the capture area
        let model = RecordingHUDModel()
        self.hudModel = model

        let hudView = RecordingHUDView(
            engine: engine,
            hudModel: model,
            mode: mode,
            onTogglePause: { [weak self] in
                onTogglePause()
                self?.syncPausedBorder(engine: engine)
            },
            onFinish: onFinish,
            onCancel: onCancel
        )
        let hosting = NSHostingView(rootView: hudView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        let hudSize = CGSize(width: ceil(fitting.width), height: ceil(fitting.height))

        let container = RecordingHUDHoverContainerView(frame: CGRect(origin: .zero, size: hudSize))
        if #available(macOS 26.0, *) {
            let glassView = NSGlassEffectView(frame: container.bounds)
            glassView.style = .regular
            glassView.cornerRadius = 16
            glassView.autoresizingMask = [.width, .height]
            #if compiler(>=6.4) // macOS 27 SDK; CI may build with an older Xcode
            if #available(macOS 27.0, *) {
                glassView.effectIsInteractive = true
            }
            #endif
            hosting.frame = glassView.bounds
            hosting.autoresizingMask = [.width, .height]
            glassView.contentView = hosting
            container.addSubview(glassView)
        } else {
            let effectView = NSVisualEffectView(frame: container.bounds)
            effectView.material = .hudWindow
            effectView.blendingMode = .behindWindow
            effectView.state = .active
            effectView.wantsLayer = true
            effectView.layer?.cornerRadius = 16
            effectView.layer?.masksToBounds = true
            effectView.autoresizingMask = [.width, .height]
            hosting.frame = effectView.bounds
            hosting.autoresizingMask = [.width, .height]
            effectView.addSubview(hosting)
            container.addSubview(effectView)
        }

        let hudOrigin = computeHUDOrigin(
            screenFrame: screen.frame,
            topLeftSelection: selectionRect,
            hudSize: hudSize
        )

        let panel = RecordingHUDPanel(
            contentRect: CGRect(origin: hudOrigin, size: hudSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        panel.setContentSize(hudSize)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.contentView = container
        panel.onRightClick = onFinish
        panel.interactiveButtonsFrameProvider = { [weak model] in model?.interactiveButtonsFrame ?? .zero }

        let hotkeys = RecordingHoverHotkeyController(mode: mode) { [weak self] action in
            guard let self, let panel = self.hudPanel, panel.frame.contains(NSEvent.mouseLocation) else {
                return
            }
            switch action {
            case .togglePauseModeKey, .togglePauseSpace, .togglePauseP:
                onTogglePause()
                self.syncPausedBorder(engine: engine)
            case .finishReturn, .finishKeypadEnter:
                onFinish()
            case .cancelEscape:
                onCancel()
            }
        }
        self.hoverHotkeys = hotkeys
        self.hudPanel = panel

        container.onHoverChanged = { [weak self] hovered in
            self?.updateHoverState(hovered)
        }

        panel.orderFrontRegardless()

        let initialHovered = panel.frame.contains(NSEvent.mouseLocation)
        updateHoverState(initialHovered)

        hoverSyncTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let panel = self.hudPanel else { return }
                let inside = panel.frame.contains(NSEvent.mouseLocation)
                self.updateHoverState(inside)
            }
        }
    }

    private func updateHoverState(_ hovered: Bool) {
        if let hudModel, hudModel.isHovered != hovered {
            hudModel.isHovered = hovered
        }
        hoverHotkeys?.setActive(hovered)
    }

    public func syncPausedBorder(engine: RecordingEngine) {
        if case .paused = engine.state {
            borderView?.isPaused = true
        } else {
            borderView?.isPaused = false
        }
    }

    public func dismiss() {
        hoverSyncTimer?.invalidate()
        hoverSyncTimer = nil

        hoverHotkeys?.stop()
        hoverHotkeys = nil

        hudModel = nil

        hudPanel?.animationBehavior = .none
        hudPanel?.orderOut(nil)
        hudPanel?.close()
        hudPanel = nil

        borderWindow?.animationBehavior = .none
        borderWindow?.orderOut(nil)
        borderWindow?.close()
        borderWindow = nil
        borderView = nil
        activeMode = nil
        activeScreen = nil
    }

    private func computeHUDOrigin(
        screenFrame: CGRect,
        topLeftSelection: CGRect,
        hudSize: CGSize
    ) -> CGPoint {
        // Convert top-left selection rect into AppKit global bottom-left coordinates.
        let selBottomY = screenFrame.maxY - topLeftSelection.maxY
        let selTopY = screenFrame.maxY - topLeftSelection.minY
        let selMidX = screenFrame.minX + topLeftSelection.midX
        let selLeftX = screenFrame.minX + topLeftSelection.minX
        let selRightX = screenFrame.minX + topLeftSelection.maxX
        let selMidY = screenFrame.maxY - topLeftSelection.midY

        let margin: CGFloat = 14
        var x = selMidX - hudSize.width / 2
        x = max(screenFrame.minX + margin, min(screenFrame.maxX - hudSize.width - margin, x))

        let belowY = selBottomY - hudSize.height - margin
        let aboveY = selTopY + margin
        let clampedVertY = max(
            screenFrame.minY + margin,
            min(screenFrame.maxY - hudSize.height - margin, selMidY - hudSize.height / 2)
        )

        let origin: CGPoint
        if belowY >= screenFrame.minY + margin {
            origin = CGPoint(x: x, y: belowY)
        } else if aboveY + hudSize.height <= screenFrame.maxY - margin {
            origin = CGPoint(x: x, y: aboveY)
        } else if selRightX + margin + hudSize.width <= screenFrame.maxX - margin {
            origin = CGPoint(x: selRightX + margin, y: clampedVertY)
        } else if selLeftX - margin - hudSize.width >= screenFrame.minX + margin {
            origin = CGPoint(x: selLeftX - margin - hudSize.width, y: clampedVertY)
        } else {
            origin = CGPoint(x: x, y: screenFrame.minY + margin)
        }

        return CGPoint(x: origin.x.rounded(), y: origin.y.rounded())
    }
}
