import AppKit
import SwiftUI
import ScreenshotterCore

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

private final class RecordingHUDPanel: NSPanel {
    var onKeyEvent: ((NSEvent) -> Bool)?
    var onRightClick: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func keyDown(with event: NSEvent) {
        if onKeyEvent?(event) == true {
            return
        }
        super.keyDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?()
    }
}

private struct RecordingHUDView: View {
    @ObservedObject var engine: RecordingEngine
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
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(isPaused ? Color.orange : Color.red)
                    .frame(width: 9, height: 9)
                    .shadow(color: (isPaused ? Color.orange : Color.red).opacity(0.7), radius: 4)

                Text(isFinalizing ? "SAVING \(mode.displayName)…" : (isPaused ? "PAUSED" : mode.displayName.uppercased()))
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(isPaused ? Color.orange : Color.white)

                Text(formattedTimer)
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .frame(minWidth: 46, alignment: .leading)
            }

            Rectangle()
                .fill(Color.white.opacity(0.18))
                .frame(width: 1, height: 18)

            Button(action: onTogglePause) {
                HStack(spacing: 4) {
                    Image(systemName: isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 10.5, weight: .bold))
                    Text(isPaused ? "Resume" : "Pause")
                        .font(.system(size: 11.5, weight: .medium))
                    Text(keyHint)
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 3.5))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isFinalizing)

            Button(action: onFinish) {
                HStack(spacing: 4) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text("Finish")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("↵")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 3.5))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isFinalizing)
            .help("Finalize Recording (Enter or Right-Click)")

            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: 24, height: 24)
                    .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isFinalizing)
            .help("Cancel Recording (Esc)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            ZStack {
                Capsule()
                    .fill(Color(nsColor: NSColor(white: 0.1, alpha: 0.90)))
                Capsule()
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
            }
        )
        .shadow(color: .black.opacity(0.38), radius: 14, x: 0, y: 6)
        .fixedSize()
    }
}

@MainActor
public final class RecordingOverlayController {
    private var borderWindow: NSWindow?
    private var borderView: RecordingBorderView?
    private var hudPanel: RecordingHUDPanel?
    private var localKeyMonitor: Any?
    private var globalRightClickMonitor: Any?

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

        // 2. Compact interactive Recording HUD panel right outside the capture area
        let hudView = RecordingHUDView(
            engine: engine,
            mode: mode,
            onTogglePause: { [weak self] in
                onTogglePause()
                self?.syncPausedBorder(engine: engine)
            },
            onFinish: onFinish,
            onCancel: onCancel
        )
        let hosting = NSHostingView(rootView: hudView)
        hosting.layoutSubtreeIfNeeded()
        let hudSize = hosting.fittingSize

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
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.contentView = hosting

        let handleKey: (NSEvent) -> Bool = { [weak self] event in
            guard let self else { return false }
            // Esc cancels
            if event.keyCode == 53 {
                onCancel()
                return true
            }
            // Enter / Return finishes
            if event.keyCode == 36 || event.keyCode == 76 {
                onFinish()
                return true
            }
            // G or V pauses/resumes active recording
            if let ch = event.charactersIgnoringModifiers?.lowercased().first {
                if (mode == .gif && ch == "g") || (mode == .video && ch == "v") {
                    onTogglePause()
                    self.syncPausedBorder(engine: engine)
                    return true
                }
            }
            return false
        }

        panel.onKeyEvent = handleKey
        panel.onRightClick = onFinish

        self.hudPanel = panel
        panel.makeKeyAndOrderFront(nil)

        // Local monitor catches keys & right-click while our HUD/app has focus
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .rightMouseDown]) { event in
            if event.type == .rightMouseDown {
                onFinish()
                return nil
            }
            return handleKey(event) ? nil : event
        }

        // Global right-click monitor outside the capture hole finishes recording conveniently
        globalRightClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .rightMouseDown) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let screen = self.activeScreen else { return }
                let mouseGlobal = NSEvent.mouseLocation
                // Convert activeTopLeftRect (top-left in screen) to AppKit global bottom-left rect
                let captureGlobal = CGRect(
                    x: screen.frame.minX + self.activeTopLeftRect.minX,
                    y: screen.frame.maxY - self.activeTopLeftRect.maxY,
                    width: self.activeTopLeftRect.width,
                    height: self.activeTopLeftRect.height
                )
                // If the user right-clicks outside the live capture area, finalize immediately
                // without interfering with right-click menus inside the recorded app!
                if !captureGlobal.contains(mouseGlobal) {
                    onFinish()
                }
            }
        }
    }

    public func syncPausedBorder(engine: RecordingEngine) {
        if case .paused = engine.state {
            borderView?.isPaused = true
        } else {
            borderView?.isPaused = false
        }
    }

    public func dismiss() {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let globalRightClickMonitor {
            NSEvent.removeMonitor(globalRightClickMonitor)
            self.globalRightClickMonitor = nil
        }
        hudPanel?.orderOut(nil)
        hudPanel?.close()
        hudPanel = nil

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

        let margin: CGFloat = 14
        var x = selMidX - hudSize.width / 2
        x = max(screenFrame.minX + margin, min(screenFrame.maxX - hudSize.width - margin, x))

        let belowY = selBottomY - hudSize.height - margin
        let aboveY = selTopY + margin
        let y: CGFloat
        if belowY >= screenFrame.minY + margin {
            y = belowY
        } else if aboveY + hudSize.height <= screenFrame.maxY - margin {
            y = aboveY
        } else {
            y = screenFrame.minY + margin
        }

        return CGPoint(x: x.rounded(), y: y.rounded())
    }
}
