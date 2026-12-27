import AppKit

/// Unobtrusive "recording" sign for full-screen recordings: the Dynamic Island where available,
/// otherwise a small red circle in the top-right corner.
@MainActor
public final class FullScreenRecordingIndicator {
    private let liveActivity = RecordingLiveActivity()
    private var dotWindow: NSWindow?

    public init() {
        liveActivity.endLeftovers()
    }

    public func show(on screen: NSScreen) async {
        dismiss()
        // Only displays with a camera housing can have an island; elsewhere the dot is clearer.
        if screen.safeAreaInsets.top > 0, await liveActivity.start() {
            return
        }
        showDot(on: screen)
    }

    public func dismiss() {
        liveActivity.end()
        dotWindow?.orderOut(nil)
        dotWindow?.close()
        dotWindow = nil
    }

    public func dismissBeforeQuitting() {
        liveActivity.endBeforeQuitting()
        dismiss()
    }

    private func showDot(on screen: NSScreen) {
        let diameter: CGFloat = 14
        let margin: CGFloat = 10
        // visibleFrame keeps the dot below the menu bar, clear of the clock.
        let frame = CGRect(
            x: screen.frame.maxX - diameter - margin,
            y: screen.visibleFrame.maxY - diameter - margin,
            width: diameter,
            height: diameter
        )

        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.animationBehavior = .none
        window.level = .statusBar
        window.ignoresMouseEvents = true
        window.sharingType = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.isReleasedWhenClosed = false

        let dot = NSView(frame: CGRect(origin: .zero, size: frame.size))
        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.systemRed.cgColor
        dot.layer?.cornerRadius = diameter / 2
        dot.layer?.borderWidth = 1.5
        dot.layer?.borderColor = NSColor.white.withAlphaComponent(0.85).cgColor
        window.contentView = dot

        window.setFrame(frame, display: true)
        window.orderFrontRegardless()
        dotWindow = window
    }
}
