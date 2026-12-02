import AppKit
import CoreGraphics
import ScreenshotterCore

private final class KeyableOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

public enum AreaSelectionOutcome: Sendable {
    case screenshot(CGImage)
    case startRecording(mode: RecordingMode, rect: CGRect)
    case cancelled
}

@MainActor
public final class AreaSelectionOverlayController {
    private var window: NSWindow?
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
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        overlayWindow.setFrame(screen.frame, display: true)
        overlayWindow.isOpaque = true
        overlayWindow.backgroundColor = .black
        overlayWindow.hasShadow = false
        overlayWindow.level = .screenSaver
        overlayWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        overlayWindow.ignoresMouseEvents = false
        overlayWindow.acceptsMouseMovedEvents = true
        overlayWindow.isReleasedWhenClosed = false

        let canvasSize = screen.frame.size
        let selectionView = AreaSelectionView(
            frame: CGRect(origin: .zero, size: canvasSize),
            backdropImage: backdropImage
        )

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

        overlayWindow.contentView = selectionView
        self.window = overlayWindow

        NSApp.activate(ignoringOtherApps: true)
        overlayWindow.makeKeyAndOrderFront(nil)
        overlayWindow.makeFirstResponder(selectionView)
        NSCursor.crosshair.set()
    }

    public func dismiss() {
        window?.orderOut(nil)
        window?.close()
        window = nil
        NSCursor.arrow.set()
    }
}
