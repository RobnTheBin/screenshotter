import AppKit
import CoreGraphics
import ScreenshotterCore

private final class KeyableOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

public enum AreaSelectionOutcome: Sendable {
    case screenshot(CGImage)
    case startRecording(mode: RecordingMode, rect: CGRect)
    case cancelled
}

@MainActor
public final class AreaSelectionOverlayController {
    private var window: NSWindow?
    private weak var selectionView: AreaSelectionView?
    private let renderer = AnnotationRenderer()

    public init() {}

    public var isActive: Bool {
        window != nil
    }

    public func present(
        on screen: NSScreen,
        backdropImage: CGImage,
        completion: @escaping (AreaSelectionOutcome) -> Void
    ) {
        dismiss()

        let overlayWindow = KeyableOverlayWindow(
            contentRect: CGRect(origin: .zero, size: screen.frame.size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        overlayWindow.setFrame(screen.frame, display: false)
        overlayWindow.isOpaque = true
        overlayWindow.backgroundColor = .black
        overlayWindow.hasShadow = false
        overlayWindow.animationBehavior = .none
        overlayWindow.isMovable = false
        overlayWindow.hidesOnDeactivate = false
        overlayWindow.sharingType = .none
        overlayWindow.level = .screenSaver
        overlayWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        overlayWindow.ignoresMouseEvents = false
        overlayWindow.acceptsMouseMovedEvents = true
        overlayWindow.isReleasedWhenClosed = false

        let canvasSize = screen.frame.size
        let selectionView = AreaSelectionView(
            frame: CGRect(origin: .zero, size: canvasSize),
            backdropImage: backdropImage
        )
        // Snapshot windows now, before the overlay is on screen, so they match the frozen backdrop.
        selectionView.elementDetector = ElementDetector(screen: screen)

        selectionView.onConfirmScreenshot = { [weak self] rect, annotations in
            guard let self else { return }
            let rendered = self.renderer.renderCroppedImage(
                fullImage: backdropImage,
                canvasPointSize: canvasSize,
                selectionRect: rect,
                annotations: annotations
            )
            self.dismiss()
            if let rendered {
                completion(.screenshot(rendered))
            } else {
                completion(.cancelled)
            }
        }

        selectionView.onStartRecording = { [weak self] mode, rect in
            self?.dismiss()
            completion(.startRecording(mode: mode, rect: rect))
        }

        selectionView.onCancel = { [weak self] in
            self?.dismiss()
            completion(.cancelled)
        }

        // The backdrop is shown as layer contents (GPU-composited, zero-copy for the IOSurface-backed
        // capture) instead of being redrawn by the selection view on every frame.
        let container = NSView(frame: CGRect(origin: .zero, size: canvasSize))
        container.wantsLayer = true
        if let layer = container.layer {
            layer.contents = backdropImage
            layer.contentsGravity = .resize
            layer.contentsScale = screen.backingScaleFactor
            layer.isOpaque = true
        }
        selectionView.autoresizingMask = [.width, .height]
        container.addSubview(selectionView)

        overlayWindow.contentView = container
        self.window = overlayWindow
        self.selectionView = selectionView
        overlayWindow.displayIfNeeded()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0
            overlayWindow.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
            overlayWindow.makeKeyAndOrderFront(nil)
            overlayWindow.makeFirstResponder(selectionView)
        }
        NSCursor.crosshair.set()
    }

    /// Records the drawn area, if there is one. Returns `false` if nothing has been drawn.
    public func recordSelection() -> Bool {
        selectionView?.recordSelection() ?? false
    }

    public func dismiss() {
        window?.animationBehavior = .none
        window?.orderOut(nil)
        window?.close()
        window = nil
        NSCursor.arrow.set()
    }
}
