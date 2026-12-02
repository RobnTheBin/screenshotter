import AppKit
import CoreGraphics
import SwiftUI
import ScreenshotterCore

private enum ResizeHandle: CaseIterable {
    case topLeft, top, topRight
    case left, right
    case bottomLeft, bottom, bottomRight

    func point(in rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft: return CGPoint(x: rect.minX, y: rect.minY)
        case .top: return CGPoint(x: rect.midX, y: rect.minY)
        case .topRight: return CGPoint(x: rect.maxX, y: rect.minY)
        case .left: return CGPoint(x: rect.minX, y: rect.midY)
        case .right: return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomLeft: return CGPoint(x: rect.minX, y: rect.maxY)
        case .bottom: return CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.maxY)
        }
    }

    var cursor: NSCursor {
        switch self {
        case .left, .right:
            return .resizeLeftRight
        case .top, .bottom:
            return .resizeUpDown
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            return .crosshair
        }
    }
}

private enum DragMode {
    case none
    case creatingSelection(origin: CGPoint)
    case movingSelection(startMouse: CGPoint, originalRect: CGRect)
    case resizingSelection(handle: ResizeHandle, startMouse: CGPoint, originalRect: CGRect)
    case drawingAnnotation
}

@MainActor
public final class AreaSelectionView: NSView, NSTextFieldDelegate {
    private let backdropImage: CGImage
    private let renderer = AnnotationRenderer()
    public let toolbarModel = AnnotationToolbarModel()

    private var toolbarHostingView: NSHostingView<AnnotationToolbarView>?
    private var activeTextField: NSTextField?
    private var activeTextOrigin: CGPoint = .zero

    private var selectionRect: CGRect?
    private var hasCommittedSelection = false
    private var dragMode: DragMode = .none

    private var annotations: [AnnotationItem] = []
    private var redoStack: [AnnotationItem] = []
    private var inProgressAnnotation: AnnotationItem?
    private var nextStepNumber: Int = 1

    private var currentMousePoint: CGPoint = .zero
    private var trackingAreaRef: NSTrackingArea?

    public var onConfirmScreenshot: ((CGRect, [AnnotationItem]) -> Void)?
    public var onStartRecording: ((RecordingMode, CGRect) -> Void)?
    public var onCancel: (() -> Void)?

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public init(frame frameRect: NSRect, backdropImage: CGImage) {
        self.backdropImage = backdropImage
        super.init(frame: frameRect)
        setupToolbar()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupToolbar() {
        toolbarModel.onSelectTool = { [weak self] _ in
            self?.commitActiveTextFieldIfNeeded()
            self?.updateCursor(for: self?.currentMousePoint ?? .zero)
            self?.needsDisplay = true
        }
        toolbarModel.onUndo = { [weak self] in self?.undoAnnotation() }
        toolbarModel.onRedo = { [weak self] in self?.redoAnnotation() }
        toolbarModel.onClear = { [weak self] in self?.clearAnnotations() }
        toolbarModel.onStartGif = { [weak self] in self?.triggerRecording(.gif) }
        toolbarModel.onStartVideo = { [weak self] in self?.triggerRecording(.video) }
        toolbarModel.onConfirm = { [weak self] in self?.confirmScreenshot() }
        toolbarModel.onCancel = { [weak self] in self?.onCancel?() }

        let hosting = NSHostingView(rootView: AnnotationToolbarView(model: toolbarModel))
        hosting.isHidden = true
        addSubview(hosting)
        self.toolbarHostingView = hosting
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 1. Draw the frozen Retina backdrop right-side up in flipped coordinates.
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(backdropImage, in: CGRect(origin: .zero, size: bounds.size))
        ctx.restoreGState()

        // 2. Dim outside the selection (or the entire screen before selection starts).
        ctx.saveGState()
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.36).cgColor)
        if let rect = selectionRect, rect.width >= 1, rect.height >= 1 {
            let path = CGMutablePath()
            path.addRect(bounds)
            path.addRect(rect)
            ctx.addPath(path)
            ctx.fillPath(using: .evenOdd)
        } else {
            ctx.fill(bounds)
        }
        ctx.restoreGState()

        // 3. Draw crosshair before a selection exists.
        if !hasCommittedSelection && selectionRect == nil {
            drawCrosshair(at: currentMousePoint, in: ctx)
            drawInitialPromptPill(in: ctx)
            return
        }

        // 4. Draw committed + in-progress annotations clipped to the selection rectangle.
        if let rect = selectionRect, rect.width >= 1, rect.height >= 1 {
            ctx.saveGState()
            ctx.clip(to: rect)
            renderer.draw(
                annotations: annotations,
                in: ctx,
                backdropImage: backdropImage,
                backdropPointSize: bounds.size
            )
            if let draft = inProgressAnnotation {
                renderer.draw(
                    item: draft,
                    in: ctx,
                    backdropImage: backdropImage,
                    backdropPointSize: bounds.size
                )
            }
            ctx.restoreGState()

            // 5. Crisp selection border + handles + live dimensions badge.
            drawSelectionChrome(rect: rect, in: ctx)
        }
    }

    private func drawCrosshair(at point: CGPoint, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.55).cgColor)
        ctx.setLineWidth(1.0)
        ctx.setLineDash(phase: 0, lengths: [4, 4])

        ctx.beginPath()
        ctx.move(to: CGPoint(x: point.x, y: 0))
        ctx.addLine(to: CGPoint(x: point.x, y: bounds.height))
        ctx.move(to: CGPoint(x: 0, y: point.y))
        ctx.addLine(to: CGPoint(x: bounds.width, y: point.y))
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawInitialPromptPill(in ctx: CGContext) {
        let text = "Drag to select area  •  G GIF  •  V Video  •  Enter / Right-Click Confirm  •  Esc Cancel"
        drawPill(
            text: text,
            centeredAt: CGPoint(x: bounds.midX, y: 44),
            fontSize: 12.5,
            in: ctx
        )
    }

    private func drawSelectionChrome(rect: CGRect, in ctx: CGContext) {
        ctx.saveGState()

        // Outer subtle dark outline + crisp white/accent border
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        ctx.setLineWidth(2.5)
        ctx.stroke(rect.insetBy(dx: -0.5, dy: -0.5))

        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
        ctx.setLineWidth(1.4)
        ctx.stroke(rect)

        // 8 resize handles once selection is committed
        if hasCommittedSelection {
            let handleRadius: CGFloat = 4.5
            for handle in ResizeHandle.allCases {
                let p = handle.point(in: rect)
                let handleRect = CGRect(
                    x: p.x - handleRadius,
                    y: p.y - handleRadius,
                    width: handleRadius * 2,
                    height: handleRadius * 2
                )
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fillEllipse(in: handleRect)
                ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
                ctx.setLineWidth(1.5)
                ctx.strokeEllipse(in: handleRect)
            }
        }

        // Dimensions badge (in actual pixels on Retina or points + pixels)
        let scale = window?.backingScaleFactor ?? 1.0
        let wPts = Int(rect.width.rounded())
        let hPts = Int(rect.height.rounded())
        let dimText: String
        if scale > 1.01 {
            dimText = "\(wPts) × \(hPts) pt  (\(Int((rect.width * scale).rounded()))×\(Int((rect.height * scale).rounded())) px)"
        } else {
            dimText = "\(wPts) × \(hPts)"
        }

        let badgeY = rect.minY > 34 ? rect.minY - 18 : rect.minY + 18
        let badgeX = min(max(rect.minX + 76, 84), bounds.width - 110)
        drawPill(text: dimText, centeredAt: CGPoint(x: badgeX, y: badgeY), fontSize: 11, in: ctx)

        ctx.restoreGState()
    }

    private func drawPill(text: String, centeredAt center: CGPoint, fontSize: CGFloat, in ctx: CGContext) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let nsStr = text as NSString
        let size = nsStr.size(withAttributes: attrs)
        let padX: CGFloat = 11
        let padY: CGFloat = 5
        let pillRect = CGRect(
            x: center.x - size.width / 2 - padX,
            y: center.y - size.height / 2 - padY,
            width: size.width + padX * 2,
            height: size.height + padY * 2
        )

        ctx.saveGState()
        let path = CGPath(
            roundedRect: pillRect,
            cornerWidth: pillRect.height / 2,
            cornerHeight: pillRect.height / 2,
            transform: nil
        )
        ctx.setFillColor(NSColor(white: 0.08, alpha: 0.84).cgColor)
        ctx.addPath(path)
        ctx.fillPath()

        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
        ctx.setLineWidth(1)
        ctx.addPath(path)
        ctx.strokePath()

        nsStr.draw(
            at: CGPoint(x: pillRect.minX + padX, y: pillRect.minY + padY),
            withAttributes: attrs
        )
        ctx.restoreGState()
    }

    // MARK: - Toolbar Layout

    private func positionToolbar() {
        guard let toolbarHostingView, let rect = selectionRect, hasCommittedSelection else {
            toolbarHostingView?.isHidden = true
            return
        }

        toolbarHostingView.isHidden = false
        toolbarHostingView.layoutSubtreeIfNeeded()
        let size = toolbarHostingView.fittingSize
        let margin: CGFloat = 12

        var x = rect.midX - size.width / 2
        x = max(margin, min(bounds.width - size.width - margin, x))

        let yBelow = rect.maxY + margin
        let yAbove = rect.minY - size.height - margin
        let y: CGFloat
        if yBelow + size.height + margin <= bounds.height {
            y = yBelow
        } else if yAbove >= margin {
            y = yAbove
        } else {
            y = max(margin, rect.maxY - size.height - margin)
        }

        toolbarHostingView.frame = CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }

    private func syncToolbarState() {
        toolbarModel.canUndo = !annotations.isEmpty
        toolbarModel.canRedo = !redoStack.isEmpty
        toolbarModel.hasAnnotations = !annotations.isEmpty
    }

    // MARK: - Mouse Handling

    public override func mouseMoved(with event: NSEvent) {
        currentMousePoint = convert(event.locationInWindow, from: nil)
        updateCursor(for: currentMousePoint)
        if !hasCommittedSelection {
            needsDisplay = true
        }
    }

    private func updateCursor(for point: CGPoint) {
        guard hasCommittedSelection, let rect = selectionRect else {
            NSCursor.crosshair.set()
            return
        }

        if let handle = hitTestHandle(at: point, in: rect) {
            handle.cursor.set()
            return
        }

        if rect.contains(point) {
            switch toolbarModel.selectedTool {
            case .select:
                NSCursor.openHand.set()
            case .text:
                NSCursor.iBeam.set()
            default:
                NSCursor.crosshair.set()
            }
        } else {
            NSCursor.arrow.set()
        }
    }

    private func hitTestHandle(at point: CGPoint, in rect: CGRect) -> ResizeHandle? {
        let hitRadius: CGFloat = 10
        for handle in ResizeHandle.allCases {
            let hp = handle.point(in: rect)
            if hypot(point.x - hp.x, point.y - hp.y) <= hitRadius {
                return handle
            }
        }
        return nil
    }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        currentMousePoint = point

        // If the click lands on the floating toolbar, let SwiftUI handle it.
        if let toolbar = toolbarHostingView, !toolbar.isHidden, toolbar.frame.contains(point) {
            super.mouseDown(with: event)
            return
        }

        // If a text input is active and user clicked elsewhere, commit it first.
        if let tf = activeTextField, !tf.frame.contains(point) {
            commitActiveTextFieldIfNeeded()
        }

        if !hasCommittedSelection {
            selectionRect = CGRect(origin: point, size: .zero)
            dragMode = .creatingSelection(origin: point)
            needsDisplay = true
            return
        }

        guard let rect = selectionRect else { return }

        // Always allow adjusting the rectangle by grabbing any of the 8 resize handles.
        if let handle = hitTestHandle(at: point, in: rect) {
            dragMode = .resizingSelection(handle: handle, startMouse: point, originalRect: rect)
            return
        }

        // If Select tool is active: move inside selection, or start fresh selection outside.
        if toolbarModel.selectedTool == .select {
            if rect.contains(point) {
                NSCursor.closedHand.set()
                dragMode = .movingSelection(startMouse: point, originalRect: rect)
            } else {
                // Re-draw selection if clicking outside while in Select mode
                selectionRect = CGRect(origin: point, size: .zero)
                hasCommittedSelection = false
                toolbarHostingView?.isHidden = true
                dragMode = .creatingSelection(origin: point)
                needsDisplay = true
            }
            return
        }

        // Annotation tools work inside the selection rectangle.
        guard rect.contains(point) else { return }

        switch toolbarModel.selectedTool {
        case .text:
            beginTextEntry(at: point)
        case .step:
            let item = AnnotationItem(
                tool: .step,
                color: toolbarModel.selectedColor,
                lineWidth: toolbarModel.lineWidth,
                start: point,
                end: point,
                stepNumber: nextStepNumber
            )
            nextStepNumber += 1
            annotations.append(item)
            redoStack.removeAll()
            syncToolbarState()
            needsDisplay = true
        case .freehand, .highlighter:
            inProgressAnnotation = AnnotationItem(
                tool: toolbarModel.selectedTool,
                color: toolbarModel.selectedColor,
                lineWidth: toolbarModel.lineWidth,
                start: point,
                end: point,
                points: [point]
            )
            dragMode = .drawingAnnotation
            needsDisplay = true
        case .arrow, .rectangle, .circle, .line, .blur:
            inProgressAnnotation = AnnotationItem(
                tool: toolbarModel.selectedTool,
                color: toolbarModel.selectedColor,
                lineWidth: toolbarModel.lineWidth,
                start: point,
                end: point
            )
            dragMode = .drawingAnnotation
            needsDisplay = true
        case .select:
            break
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        let point = clampedToBounds(convert(event.locationInWindow, from: nil))
        currentMousePoint = point

        switch dragMode {
        case .none:
            break

        case .creatingSelection(let origin):
            let minX = min(origin.x, point.x)
            let minY = min(origin.y, point.y)
            let maxX = max(origin.x, point.x)
            let maxY = max(origin.y, point.y)
            selectionRect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            needsDisplay = true

        case .movingSelection(let startMouse, let originalRect):
            let dx = point.x - startMouse.x
            let dy = point.y - startMouse.y
            var moved = originalRect.offsetBy(dx: dx, dy: dy)
            moved.origin.x = max(0, min(bounds.width - moved.width, moved.origin.x))
            moved.origin.y = max(0, min(bounds.height - moved.height, moved.origin.y))
            selectionRect = moved
            positionToolbar()
            needsDisplay = true

        case .resizingSelection(let handle, let startMouse, let originalRect):
            let dx = point.x - startMouse.x
            let dy = point.y - startMouse.y
            selectionRect = resizedRect(originalRect, handle: handle, dx: dx, dy: dy)
            positionToolbar()
            needsDisplay = true

        case .drawingAnnotation:
            guard var draft = inProgressAnnotation else { return }
            let constrainedPoint = applyShiftConstraintIfNeeded(
                start: draft.start.cgPoint,
                current: point,
                tool: draft.tool,
                shiftHeld: event.modifierFlags.contains(.shift)
            )
            if draft.tool == .freehand || draft.tool == .highlighter {
                draft.points.append(AnnotationPoint(constrainedPoint))
                draft.end = AnnotationPoint(constrainedPoint)
            } else {
                draft.end = AnnotationPoint(constrainedPoint)
            }
            inProgressAnnotation = draft
            needsDisplay = true
        }
    }

    public override func mouseUp(with event: NSEvent) {
        defer {
            dragMode = .none
            updateCursor(for: currentMousePoint)
        }

        switch dragMode {
        case .creatingSelection:
            if let rect = selectionRect, rect.width >= 6, rect.height >= 6 {
                hasCommittedSelection = true
                toolbarModel.statusMessage = nil
                positionToolbar()
            } else {
                selectionRect = nil
                hasCommittedSelection = false
            }
            needsDisplay = true

        case .movingSelection, .resizingSelection:
            positionToolbar()
            needsDisplay = true

        case .drawingAnnotation:
            if let draft = inProgressAnnotation {
                let isSignificant: Bool
                switch draft.tool {
                case .freehand, .highlighter:
                    isSignificant = draft.points.count >= 2
                default:
                    isSignificant = hypot(draft.end.x - draft.start.x, draft.end.y - draft.start.y) >= 3
                }
                if isSignificant {
                    annotations.append(draft)
                    redoStack.removeAll()
                    syncToolbarState()
                }
            }
            inProgressAnnotation = nil
            needsDisplay = true

        case .none:
            break
        }
    }

    public override func rightMouseDown(with event: NSEvent) {
        commitActiveTextFieldIfNeeded()
        if hasCommittedSelection {
            confirmScreenshot()
        } else {
            onCancel?()
        }
    }

    // MARK: - Keyboard Handling

    public override func keyDown(with event: NSEvent) {
        // Ignore single-key shortcuts while typing inside the inline text field.
        if activeTextField != nil {
            super.keyDown(with: event)
            return
        }

        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Undo / Redo
        if mods.contains(.command), let chars = event.charactersIgnoringModifiers?.lowercased() {
            if chars == "z" {
                if mods.contains(.shift) {
                    redoAnnotation()
                } else {
                    undoAnnotation()
                }
                return
            }
        }

        // Escape: cancel
        if event.keyCode == 53 {
            onCancel?()
            return
        }

        // Enter / Return: confirm screenshot
        if event.keyCode == 36 || event.keyCode == 76 {
            confirmScreenshot()
            return
        }

        // Arrow keys nudge selection rectangle (1pt, or 10pt with Shift)
        if hasCommittedSelection, let rect = selectionRect {
            let step: CGFloat = mods.contains(.shift) ? 10 : 1
            var nudged = rect
            var handledArrow = true
            switch event.keyCode {
            case 123: nudged.origin.x = max(0, rect.origin.x - step) // Left
            case 124: nudged.origin.x = min(bounds.width - rect.width, rect.origin.x + step) // Right
            case 126: nudged.origin.y = max(0, rect.origin.y - step) // Up
            case 125: nudged.origin.y = min(bounds.height - rect.height, rect.origin.y + step) // Down
            default: handledArrow = false
            }
            if handledArrow {
                selectionRect = nudged
                positionToolbar()
                needsDisplay = true
                return
            }
        }

        // Single-letter shortcuts (when no Cmd/Ctrl/Option held)
        guard mods.subtracting(.shift).isEmpty,
              let keyChar = event.charactersIgnoringModifiers?.lowercased().first else {
            return
        }

        // Reserved recording keys: G (GIF) and V (Video)
        if keyChar == "g" {
            triggerRecording(.gif)
            return
        }
        if keyChar == "v" {
            triggerRecording(.video)
            return
        }

        // Drawing tool shortcuts: A, F, R, C, T, L, H, B, N, S
        if let tool = AnnotationTool.tool(forKey: keyChar) {
            toolbarModel.selectedTool = tool
            updateCursor(for: currentMousePoint)
            needsDisplay = true
            return
        }
    }

    // MARK: - Inline Text Input

    private func beginTextEntry(at point: CGPoint) {
        commitActiveTextFieldIfNeeded()

        let fontSize = max(16.0, toolbarModel.lineWidth * 5.2)
        let field = NSTextField(frame: CGRect(x: point.x, y: point.y - 4, width: 280, height: fontSize + 14))
        field.isBordered = false
        field.drawsBackground = true
        field.backgroundColor = NSColor.black.withAlphaComponent(0.35)
        field.wantsLayer = true
        field.layer?.cornerRadius = 5
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        field.textColor = NSColor(
            red: toolbarModel.selectedColor.red,
            green: toolbarModel.selectedColor.green,
            blue: toolbarModel.selectedColor.blue,
            alpha: 1.0
        )
        field.placeholderString = "Type text… (Enter to place)"
        field.delegate = self

        addSubview(field)
        activeTextField = field
        activeTextOrigin = point
        window?.makeFirstResponder(field)
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitActiveTextFieldIfNeeded()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelActiveTextField()
            return true
        }
        return false
    }

    private func commitActiveTextFieldIfNeeded() {
        guard let field = activeTextField else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let fontSize = Double(field.font?.pointSize ?? 20)
        field.removeFromSuperview()
        activeTextField = nil
        window?.makeFirstResponder(self)

        if !text.isEmpty {
            let item = AnnotationItem(
                tool: .text,
                color: toolbarModel.selectedColor,
                lineWidth: toolbarModel.lineWidth,
                start: activeTextOrigin,
                end: activeTextOrigin,
                text: text,
                fontSize: fontSize
            )
            annotations.append(item)
            redoStack.removeAll()
            syncToolbarState()
            needsDisplay = true
        }
    }

    private func cancelActiveTextField() {
        activeTextField?.removeFromSuperview()
        activeTextField = nil
        window?.makeFirstResponder(self)
    }

    // MARK: - Actions

    private func undoAnnotation() {
        guard let last = annotations.popLast() else { return }
        if last.tool == .step {
            nextStepNumber = max(1, nextStepNumber - 1)
        }
        redoStack.append(last)
        syncToolbarState()
        needsDisplay = true
    }

    private func redoAnnotation() {
        guard let item = redoStack.popLast() else { return }
        if item.tool == .step {
            nextStepNumber = max(nextStepNumber, item.stepNumber + 1)
        }
        annotations.append(item)
        syncToolbarState()
        needsDisplay = true
    }

    private func clearAnnotations() {
        annotations.removeAll()
        redoStack.removeAll()
        nextStepNumber = 1
        syncToolbarState()
        needsDisplay = true
    }

    private func confirmScreenshot() {
        commitActiveTextFieldIfNeeded()
        guard let rect = selectionRect, rect.width >= 4, rect.height >= 4 else {
            showTemporaryHint("Draw an area first to capture")
            return
        }
        onConfirmScreenshot?(rect, annotations)
    }

    private func triggerRecording(_ mode: RecordingMode) {
        commitActiveTextFieldIfNeeded()
        guard let rect = selectionRect, hasCommittedSelection, rect.width >= 12, rect.height >= 12 else {
            showTemporaryHint("Draw an area first, then press \(mode == .gif ? "G (GIF)" : "V (Video)")")
            return
        }
        onStartRecording?(mode, rect)
    }

    private func showTemporaryHint(_ message: String) {
        toolbarModel.statusMessage = message
        positionToolbar()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            if self?.toolbarModel.statusMessage == message {
                self?.toolbarModel.statusMessage = nil
                self?.positionToolbar()
            }
        }
    }

    // MARK: - Geometry Helpers

    private func clampedToBounds(_ pt: CGPoint) -> CGPoint {
        CGPoint(
            x: max(0, min(bounds.width, pt.x)),
            y: max(0, min(bounds.height, pt.y))
        )
    }

    private func resizedRect(_ original: CGRect, handle: ResizeHandle, dx: CGFloat, dy: CGFloat) -> CGRect {
        var minX = original.minX
        var maxX = original.maxX
        var minY = original.minY
        var maxY = original.maxY
        let minDim: CGFloat = 12

        switch handle {
        case .topLeft:
            minX = min(maxX - minDim, max(0, original.minX + dx))
            minY = min(maxY - minDim, max(0, original.minY + dy))
        case .top:
            minY = min(maxY - minDim, max(0, original.minY + dy))
        case .topRight:
            maxX = max(minX + minDim, min(bounds.width, original.maxX + dx))
            minY = min(maxY - minDim, max(0, original.minY + dy))
        case .left:
            minX = min(maxX - minDim, max(0, original.minX + dx))
        case .right:
            maxX = max(minX + minDim, min(bounds.width, original.maxX + dx))
        case .bottomLeft:
            minX = min(maxX - minDim, max(0, original.minX + dx))
            maxY = max(minY + minDim, min(bounds.height, original.maxY + dy))
        case .bottom:
            maxY = max(minY + minDim, min(bounds.height, original.maxY + dy))
        case .bottomRight:
            maxX = max(minX + minDim, min(bounds.width, original.maxX + dx))
            maxY = max(minY + minDim, min(bounds.height, original.maxY + dy))
        }

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func applyShiftConstraintIfNeeded(
        start: CGPoint,
        current: CGPoint,
        tool: AnnotationTool,
        shiftHeld: Bool
    ) -> CGPoint {
        guard shiftHeld else { return current }
        let dx = current.x - start.x
        let dy = current.y - start.y

        switch tool {
        case .rectangle, .circle:
            let side = max(abs(dx), abs(dy))
            return CGPoint(
                x: start.x + (dx >= 0 ? side : -side),
                y: start.y + (dy >= 0 ? side : -side)
            )
        case .line, .arrow:
            let angle = atan2(dy, dx)
            let snapped = (angle / (.pi / 4)).rounded() * (.pi / 4)
            let dist = hypot(dx, dy)
            return CGPoint(
                x: start.x + cos(snapped) * dist,
                y: start.y + sin(snapped) * dist
            )
        default:
            return current
        }
    }
}
