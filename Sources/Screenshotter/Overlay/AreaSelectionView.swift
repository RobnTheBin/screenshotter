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
    case creatingSelection(origin: CGPoint, canCancelOnClick: Bool)
    case pendingOutsideClickOrReselect(origin: CGPoint)
    case movingSelection(startMouse: CGPoint, originalRect: CGRect)
    case resizingSelection(handle: ResizeHandle, startMouse: CGPoint, originalRect: CGRect)
    case drawingAnnotation(startedOutsideSelection: Bool)
    case movingAnnotations(
        ids: Set<UUID>,
        clickedID: UUID,
        narrowOnSimpleClick: Bool,
        startMouse: CGPoint,
        originalItems: [UUID: AnnotationItem],
        didMutate: Bool
    )
    case editingAnnotationHandle(id: UUID, handle: AnnotationHandle, originalItem: AnnotationItem, didMutate: Bool)
    case transformingAnnotationGroup(
        ids: Set<UUID>,
        handle: AnnotationHandle,
        originalBounds: CGRect,
        originalItems: [UUID: AnnotationItem],
        didMutate: Bool
    )
}

@MainActor
public final class AreaSelectionView: NSView, NSTextFieldDelegate {
    private let backdropImage: CGImage
    private let renderer = AnnotationRenderer()
    public let toolbarModel = AnnotationToolbarModel()

    private var toolbarHostingView: NSHostingView<AnnotationToolbarView>?
    private var activeTextField: NSTextField?
    private var activeTextOrigin: CGPoint = .zero
    private var editingExistingTextID: UUID?

    private var selectionRect: CGRect?
    private var hasCommittedSelection = false
    private var dragMode: DragMode = .none

    private var annotations: [AnnotationItem] = []
    private var undoSnapshots: [[AnnotationItem]] = []
    private var redoSnapshots: [[AnnotationItem]] = []
    private var selectedAnnotationIDs: Set<UUID> = []
    private var strokeEditUndoSnapshot: [AnnotationItem]?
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
        toolbarModel.onSelectTool = { [weak self] tool in
            self?.selectOrToggleTool(tool)
        }
        toolbarModel.onSelectColor = { [weak self] color in
            self?.applySelectedColorToSelectionIfNeeded(color)
        }
        toolbarModel.onStrokeWidthChanged = { [weak self] width in
            self?.applyStrokeWidthToSelectionIfNeeded(width)
        }
        toolbarModel.onStrokeEditingChanged = { [weak self] editing in
            self?.handleStrokeEditingChanged(editing)
        }
        toolbarModel.onStrokePreviewChanged = { [weak self] in
            self?.needsDisplay = true
        }
        toolbarModel.onUndo = { [weak self] in self?.undoAnnotation() }
        toolbarModel.onRedo = { [weak self] in self?.redoAnnotation() }
        toolbarModel.onClear = { [weak self] in self?.clearAnnotations() }
        toolbarModel.onDeleteOrClear = { [weak self] in
            guard let self else { return }
            if !self.selectedAnnotationIDs.isEmpty {
                self.deleteSelectedAnnotations()
            } else {
                self.clearAnnotations()
            }
        }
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

        // 3. Draw committed + in-progress annotations across the entire overlay (even outside the selection).
        if !annotations.isEmpty || inProgressAnnotation != nil {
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
        }

        // 4. Draw crosshair before a selection exists.
        if !hasCommittedSelection && selectionRect == nil {
            drawCrosshair(at: currentMousePoint, in: ctx)
            drawInitialPromptPill(in: ctx)
            return
        }

        // 5. Crisp selection border + handles + live dimensions badge.
        if let rect = selectionRect, rect.width >= 1, rect.height >= 1 {
            drawSelectionChrome(rect: rect, in: ctx)
        }

        // 6. Selected annotation handles & group transform outline in Select / Edit mode.
        if toolbarModel.selectedTool == .select && !selectedAnnotationIDs.isEmpty {
            let selected = selectedAnnotations()
            if selected.count == 1, let single = selected.first {
                drawSelectedAnnotationChrome(item: single, in: ctx)
            } else if selected.count > 1, let groupRect = selectedGroupBounds() {
                drawMultiSelectedAnnotationsChrome(items: selected, groupRect: groupRect, in: ctx)
            }
        }

        // 7. Live 1:1 stroke size preview pill while dragging the stroke slider.
        if toolbarModel.isAdjustingStroke {
            drawStrokePreviewOverlay(in: ctx)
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

    private func drawStrokePreviewOverlay(in ctx: CGContext) {
        let lineWidth = toolbarModel.lineWidth
        let color = toolbarModel.selectedColor
        let tool = toolbarModel.selectedTool

        let sampleHeight: CGFloat
        switch tool {
        case .highlighter:
            sampleHeight = max(14.0, lineWidth * 4.5)
        case .text:
            sampleHeight = max(16.0, lineWidth * 5.2) * 1.2
        case .step:
            sampleHeight = max(13.0, lineWidth * 3.8) * 2.0
        default:
            sampleHeight = max(24.0, lineWidth + 16.0)
        }

        let pillWidth: CGFloat = 224.0
        let pillHeight = max(56.0, sampleHeight + 24.0)
        let margin: CGFloat = 12.0

        let anchorFrame: CGRect
        if let toolbar = toolbarHostingView, !toolbar.isHidden {
            anchorFrame = toolbar.frame
        } else {
            anchorFrame = selectionRect ?? bounds
        }

        let pillX = max(margin, min(bounds.width - pillWidth - margin, anchorFrame.midX - pillWidth / 2))
        let yAbove = anchorFrame.minY - pillHeight - 10
        let yBelow = anchorFrame.maxY + 10
        let pillY: CGFloat
        if yAbove >= margin {
            pillY = yAbove
        } else if yBelow + pillHeight <= bounds.height - margin {
            pillY = yBelow
        } else {
            pillY = margin
        }

        let pillRect = CGRect(x: pillX.rounded(), y: pillY.rounded(), width: pillWidth, height: pillHeight)

        ctx.saveGState()
        let path = CGPath(roundedRect: pillRect, cornerWidth: 12, cornerHeight: 12, transform: nil)
        ctx.setFillColor(NSColor(white: 0.08, alpha: 0.90).cgColor)
        ctx.addPath(path)
        ctx.fillPath()

        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.20).cgColor)
        ctx.setLineWidth(1)
        ctx.addPath(path)
        ctx.strokePath()

        let sampleLeft = pillRect.minX + 18
        let sampleRight = pillRect.maxX - 74
        let sampleMidX = (sampleLeft + sampleRight) * 0.5
        let midY = pillRect.midY

        switch tool {
        case .highlighter:
            let preview = AnnotationItem(
                tool: .highlighter,
                color: color,
                lineWidth: lineWidth,
                points: [CGPoint(x: sampleLeft + 8, y: midY), CGPoint(x: sampleRight - 8, y: midY)]
            )
            renderer.draw(item: preview, in: ctx)

        case .text:
            let fontSize = max(16.0, lineWidth * 5.2)
            let preview = AnnotationItem(
                tool: .text,
                color: color,
                lineWidth: lineWidth,
                start: CGPoint(x: sampleLeft, y: midY - fontSize * 0.62),
                text: "Aa",
                fontSize: fontSize
            )
            renderer.draw(item: preview, in: ctx)

        case .step:
            let preview = AnnotationItem(
                tool: .step,
                color: color,
                lineWidth: lineWidth,
                start: CGPoint(x: sampleMidX, y: midY),
                stepNumber: 1
            )
            renderer.draw(item: preview, in: ctx)

        case .arrow:
            let preview = AnnotationItem(
                tool: .arrow,
                color: color,
                lineWidth: lineWidth,
                start: CGPoint(x: sampleLeft, y: midY + 5),
                end: CGPoint(x: sampleRight, y: midY - 5)
            )
            renderer.draw(item: preview, in: ctx)

        default:
            let pts: [CGPoint] = [
                CGPoint(x: sampleLeft, y: midY + 4),
                CGPoint(x: sampleLeft + (sampleRight - sampleLeft) * 0.33, y: midY - 7),
                CGPoint(x: sampleLeft + (sampleRight - sampleLeft) * 0.66, y: midY + 7),
                CGPoint(x: sampleRight, y: midY - 4)
            ]
            let preview = AnnotationItem(
                tool: .freehand,
                color: color,
                lineWidth: lineWidth,
                points: pts
            )
            renderer.draw(item: preview, in: ctx)
        }

        let readout = String(format: "%.1f pt", lineWidth) as NSString
        let readoutAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.92)
        ]
        let readoutSize = readout.size(withAttributes: readoutAttrs)
        readout.draw(
            at: CGPoint(x: pillRect.maxX - 16 - readoutSize.width, y: pillRect.midY - readoutSize.height / 2),
            withAttributes: readoutAttrs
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

    private func drawSelectedAnnotationChrome(item: AnnotationItem, in ctx: CGContext) {
        ctx.saveGState()
        let accent = NSColor.controlAccentColor.cgColor

        switch item.tool {
        case .arrow, .line:
            ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.75).cgColor)
            ctx.setLineWidth(1.25)
            ctx.setLineDash(phase: 0, lengths: [4, 4])
            ctx.beginPath()
            ctx.move(to: item.start.cgPoint)
            ctx.addLine(to: item.end.cgPoint)
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])

        case .rectangle, .circle, .blur:
            let box = item.boundingRect.insetBy(dx: -3, dy: -3)
            ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor)
            ctx.setLineWidth(1.25)
            ctx.setLineDash(phase: 0, lengths: [5, 4])
            ctx.stroke(box)
            ctx.setLineDash(phase: 0, lengths: [])

        case .freehand, .highlighter, .text, .step:
            let boundsRect = item.visualBounds(textSizeProvider: { [weak self] text, size in
                self?.measureTextSize(text, fontSize: size) ?? .zero
            }).insetBy(dx: -6, dy: -6)
            let path = CGPath(roundedRect: boundsRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.65).cgColor)
            ctx.setLineWidth(2.2)
            ctx.setLineDash(phase: 0, lengths: [5, 4])
            ctx.addPath(path)
            ctx.strokePath()

            ctx.setStrokeColor(accent)
            ctx.setLineWidth(1.25)
            ctx.addPath(path)
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])

        case .select:
            break
        }

        let handleRadius: CGFloat = 5.5
        for handle in item.editableHandles {
            let p = item.handlePoint(for: handle)
            let handleRect = CGRect(
                x: p.x - handleRadius,
                y: p.y - handleRadius,
                width: handleRadius * 2,
                height: handleRadius * 2
            )
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: handleRect)
            ctx.setStrokeColor(accent)
            ctx.setLineWidth(2.0)
            ctx.strokeEllipse(in: handleRect)
        }

        ctx.restoreGState()
    }

    private func drawMultiSelectedAnnotationsChrome(items: [AnnotationItem], groupRect: CGRect, in ctx: CGContext) {
        ctx.saveGState()
        let accent = NSColor.controlAccentColor.cgColor

        for item in items {
            let itemBounds = item.visualBounds(textSizeProvider: { [weak self] text, size in
                self?.measureTextSize(text, fontSize: size) ?? .zero
            }).insetBy(dx: -3, dy: -3)
            let itemPath = CGPath(roundedRect: itemBounds, cornerWidth: 5, cornerHeight: 5, transform: nil)
            ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.55).cgColor)
            ctx.setLineWidth(1.1)
            ctx.setLineDash(phase: 0, lengths: [3, 3])
            ctx.addPath(itemPath)
            ctx.strokePath()
        }

        let padded = groupRect.insetBy(dx: -6, dy: -6)
        let groupPath = CGPath(roundedRect: padded, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.70).cgColor)
        ctx.setLineWidth(2.4)
        ctx.setLineDash(phase: 0, lengths: [5, 4])
        ctx.addPath(groupPath)
        ctx.strokePath()

        ctx.setStrokeColor(accent)
        ctx.setLineWidth(1.35)
        ctx.addPath(groupPath)
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])

        let corners = [
            CGPoint(x: padded.minX, y: padded.minY),
            CGPoint(x: padded.maxX, y: padded.minY),
            CGPoint(x: padded.minX, y: padded.maxY),
            CGPoint(x: padded.maxX, y: padded.maxY)
        ]
        let handleRadius: CGFloat = 5.5
        for p in corners {
            let handleRect = CGRect(
                x: p.x - handleRadius,
                y: p.y - handleRadius,
                width: handleRadius * 2,
                height: handleRadius * 2
            )
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: handleRect)
            ctx.setStrokeColor(accent)
            ctx.setLineWidth(2.0)
            ctx.strokeEllipse(in: handleRect)
        }

        ctx.restoreGState()
    }

    private func selectedAnnotations() -> [AnnotationItem] {
        annotations.filter { selectedAnnotationIDs.contains($0.id) }
    }

    private func selectedGroupBounds() -> CGRect? {
        let items = selectedAnnotations()
        guard !items.isEmpty else { return nil }
        return AnnotationItem.groupBounds(of: items) { [weak self] text, size in
            self?.measureTextSize(text, fontSize: size) ?? .zero
        }
    }

    private func hitTestGroupHandle(at point: CGPoint, in groupRect: CGRect, tolerance: CGFloat = 10.0) -> AnnotationHandle? {
        let padded = groupRect.insetBy(dx: -6, dy: -6)
        let corners: [(AnnotationHandle, CGPoint)] = [
            (.topLeft, CGPoint(x: padded.minX, y: padded.minY)),
            (.topRight, CGPoint(x: padded.maxX, y: padded.minY)),
            (.bottomLeft, CGPoint(x: padded.minX, y: padded.maxY)),
            (.bottomRight, CGPoint(x: padded.maxX, y: padded.maxY))
        ]
        var best: AnnotationHandle?
        var bestDist = tolerance
        for (handle, cornerPoint) in corners {
            let d = hypot(point.x - cornerPoint.x, point.y - cornerPoint.y)
            if d <= bestDist {
                bestDist = d
                best = handle
            }
        }
        return best
    }

    private func syncToolbarState() {
        toolbarModel.canUndo = !undoSnapshots.isEmpty
        toolbarModel.canRedo = !redoSnapshots.isEmpty
        toolbarModel.hasAnnotations = !annotations.isEmpty
        toolbarModel.selectedAnnotationCount = selectedAnnotationIDs.count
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
        if let toolbar = toolbarHostingView, !toolbar.isHidden, toolbar.frame.contains(point) {
            NSCursor.arrow.set()
            return
        }

        guard hasCommittedSelection, let rect = selectionRect else {
            NSCursor.crosshair.set()
            return
        }

        if toolbarModel.selectedTool == .select {
            let selected = selectedAnnotations()
            if selected.count == 1,
               let single = selected.first,
               single.hitTestHandle(at: point) != nil {
                NSCursor.crosshair.set()
                return
            }
            if selected.count > 1,
               let groupRect = selectedGroupBounds(),
               hitTestGroupHandle(at: point, in: groupRect) != nil {
                NSCursor.crosshair.set()
                return
            }
            if hitTestAnnotation(at: point) != nil {
                NSCursor.pointingHand.set()
                return
            }
        }

        if let handle = hitTestHandle(at: point, in: rect) {
            handle.cursor.set()
            return
        }

        switch toolbarModel.selectedTool {
        case .select:
            if rect.contains(point) {
                NSCursor.openHand.set()
            } else {
                NSCursor.arrow.set()
            }
        case .text:
            NSCursor.iBeam.set()
        default:
            NSCursor.crosshair.set()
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

    private func measureTextSize(_ text: String, fontSize: Double) -> CGSize {
        let effective = max(12.0, fontSize)
        let lines = text.components(separatedBy: .newlines)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: effective, weight: .semibold)
        ]
        var maxWidth: CGFloat = 20
        for line in lines {
            let w = (line as NSString).size(withAttributes: attrs).width
            maxWidth = max(maxWidth, w)
        }
        let lineHeight = effective * 1.28
        let totalHeight = CGFloat(max(1, lines.count)) * lineHeight
        return CGSize(width: maxWidth, height: totalHeight)
    }

    private func hitTestAnnotation(at point: CGPoint) -> AnnotationItem? {
        annotations.reversed().first { item in
            item.hitTest(point: point) { [weak self] text, fontSize in
                self?.measureTextSize(text, fontSize: fontSize) ?? .zero
            }
        }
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
            dragMode = .creatingSelection(origin: point, canCancelOnClick: true)
            needsDisplay = true
            return
        }

        guard let rect = selectionRect else { return }

        // If Select / Edit tool is active: edit annotation/group handles, select/multi-select/move annotations,
        // resize/move selection area, or single-click outside to exit / drag outside to reselect.
        if toolbarModel.selectedTool == .select {
            let selected = selectedAnnotations()
            if selected.count == 1,
               let single = selected.first,
               let annotationHandle = single.hitTestHandle(at: point) {
                dragMode = .editingAnnotationHandle(
                    id: single.id,
                    handle: annotationHandle,
                    originalItem: single,
                    didMutate: false
                )
                return
            }

            if selected.count > 1,
               let groupRect = selectedGroupBounds(),
               let groupHandle = hitTestGroupHandle(at: point, in: groupRect) {
                let originals = Dictionary(uniqueKeysWithValues: selected.map { ($0.id, $0) })
                dragMode = .transformingAnnotationGroup(
                    ids: selectedAnnotationIDs,
                    handle: groupHandle,
                    originalBounds: groupRect,
                    originalItems: originals,
                    didMutate: false
                )
                return
            }

            let shiftHeld = event.modifierFlags.contains(.shift)

            if let hit = hitTestAnnotation(at: point) {
                if shiftHeld {
                    if selectedAnnotationIDs.contains(hit.id) {
                        selectedAnnotationIDs.remove(hit.id)
                        syncToolbarState()
                        needsDisplay = true
                        dragMode = .none
                        return
                    } else {
                        selectedAnnotationIDs.insert(hit.id)
                        toolbarModel.selectedColor = hit.color
                        toolbarModel.lineWidth = hit.lineWidth
                        syncToolbarState()
                        needsDisplay = true
                        let currentSelected = selectedAnnotations()
                        let originals = Dictionary(uniqueKeysWithValues: currentSelected.map { ($0.id, $0) })
                        NSCursor.closedHand.set()
                        dragMode = .movingAnnotations(
                            ids: selectedAnnotationIDs,
                            clickedID: hit.id,
                            narrowOnSimpleClick: false,
                            startMouse: point,
                            originalItems: originals,
                            didMutate: false
                        )
                        return
                    }
                } else if selectedAnnotationIDs.contains(hit.id) && selectedAnnotationIDs.count > 1 {
                    let originals = Dictionary(uniqueKeysWithValues: selected.map { ($0.id, $0) })
                    NSCursor.closedHand.set()
                    dragMode = .movingAnnotations(
                        ids: selectedAnnotationIDs,
                        clickedID: hit.id,
                        narrowOnSimpleClick: true,
                        startMouse: point,
                        originalItems: originals,
                        didMutate: false
                    )
                    return
                } else {
                    selectedAnnotationIDs = [hit.id]
                    toolbarModel.selectedColor = hit.color
                    toolbarModel.lineWidth = hit.lineWidth
                    syncToolbarState()
                    needsDisplay = true

                    if event.clickCount == 2 && hit.tool == .text {
                        beginTextEntry(at: hit.start.cgPoint, editingItem: hit)
                    } else {
                        NSCursor.closedHand.set()
                        dragMode = .movingAnnotations(
                            ids: [hit.id],
                            clickedID: hit.id,
                            narrowOnSimpleClick: false,
                            startMouse: point,
                            originalItems: [hit.id: hit],
                            didMutate: false
                        )
                    }
                    return
                }
            }

            if shiftHeld {
                return
            }

            if !selectedAnnotationIDs.isEmpty {
                selectedAnnotationIDs.removeAll()
                syncToolbarState()
                needsDisplay = true
            }

            if let handle = hitTestHandle(at: point, in: rect) {
                dragMode = .resizingSelection(handle: handle, startMouse: point, originalRect: rect)
                return
            }

            if rect.contains(point) {
                NSCursor.closedHand.set()
                dragMode = .movingSelection(startMouse: point, originalRect: rect)
            } else {
                dragMode = .pendingOutsideClickOrReselect(origin: point)
            }
            return
        }

        // Always allow adjusting the selection rectangle by grabbing any of the 8 resize handles.
        if let handle = hitTestHandle(at: point, in: rect) {
            dragMode = .resizingSelection(handle: handle, startMouse: point, originalRect: rect)
            return
        }

        if !selectedAnnotationIDs.isEmpty {
            selectedAnnotationIDs.removeAll()
            syncToolbarState()
        }

        let startedOutsideSelection = !rect.contains(point)

        // Annotation tools work anywhere across the overlay (inside or outside the selection rectangle).
        switch toolbarModel.selectedTool {
        case .text:
            beginTextEntry(at: point)
        case .step:
            pushUndoSnapshot(annotations)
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
            dragMode = .drawingAnnotation(startedOutsideSelection: startedOutsideSelection)
            needsDisplay = true
        case .arrow, .rectangle, .circle, .line, .blur:
            inProgressAnnotation = AnnotationItem(
                tool: toolbarModel.selectedTool,
                color: toolbarModel.selectedColor,
                lineWidth: toolbarModel.lineWidth,
                start: point,
                end: point
            )
            dragMode = .drawingAnnotation(startedOutsideSelection: startedOutsideSelection)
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

        case .pendingOutsideClickOrReselect(let origin):
            guard hypot(point.x - origin.x, point.y - origin.y) >= 6 else { return }
            selectedAnnotationIDs.removeAll()
            hasCommittedSelection = false
            toolbarHostingView?.isHidden = true
            let minX = min(origin.x, point.x)
            let minY = min(origin.y, point.y)
            let maxX = max(origin.x, point.x)
            let maxY = max(origin.y, point.y)
            selectionRect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            dragMode = .creatingSelection(origin: origin, canCancelOnClick: false)
            syncToolbarState()
            needsDisplay = true

        case .creatingSelection(let origin, _):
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

        case .movingAnnotations(let ids, let clickedID, let narrowOnSimpleClick, let startMouse, let originalItems, let didMutate):
            let dx = point.x - startMouse.x
            let dy = point.y - startMouse.y
            if !didMutate && hypot(dx, dy) < 2 {
                return
            }
            if !didMutate {
                pushUndoSnapshot(annotations)
            }
            for idx in annotations.indices where ids.contains(annotations[idx].id) {
                if let orig = originalItems[annotations[idx].id] {
                    var updated = orig
                    updated.translate(dx: dx, dy: dy)
                    annotations[idx] = updated
                }
            }
            dragMode = .movingAnnotations(
                ids: ids,
                clickedID: clickedID,
                narrowOnSimpleClick: narrowOnSimpleClick,
                startMouse: startMouse,
                originalItems: originalItems,
                didMutate: true
            )
            needsDisplay = true

        case .editingAnnotationHandle(let id, let handle, let originalItem, let didMutate):
            guard let idx = annotations.firstIndex(where: { $0.id == id }) else { return }
            if !didMutate {
                pushUndoSnapshot(annotations)
            }
            var updated = originalItem
            updated.applyHandleDrag(
                handle: handle,
                to: point,
                original: originalItem,
                shiftHeld: event.modifierFlags.contains(.shift)
            )
            annotations[idx] = updated
            dragMode = .editingAnnotationHandle(id: id, handle: handle, originalItem: originalItem, didMutate: true)
            needsDisplay = true

        case .transformingAnnotationGroup(let ids, let handle, let originalBounds, let originalItems, let didMutate):
            if !didMutate {
                pushUndoSnapshot(annotations)
            }
            let unpaddedTarget: CGPoint
            switch handle {
            case .topLeft: unpaddedTarget = CGPoint(x: point.x + 6, y: point.y + 6)
            case .topRight: unpaddedTarget = CGPoint(x: point.x - 6, y: point.y + 6)
            case .bottomLeft: unpaddedTarget = CGPoint(x: point.x + 6, y: point.y - 6)
            case .bottomRight: unpaddedTarget = CGPoint(x: point.x - 6, y: point.y - 6)
            case .start, .end: unpaddedTarget = point
            }
            let newBounds = AnnotationItem.resizedGroupBounds(
                from: originalBounds,
                handle: handle,
                to: unpaddedTarget,
                shiftHeld: event.modifierFlags.contains(.shift)
            )
            for idx in annotations.indices where ids.contains(annotations[idx].id) {
                if let orig = originalItems[annotations[idx].id] {
                    var updated = orig
                    updated.applyGroupTransform(from: originalBounds, to: newBounds, original: orig)
                    annotations[idx] = updated
                }
            }
            dragMode = .transformingAnnotationGroup(
                ids: ids,
                handle: handle,
                originalBounds: originalBounds,
                originalItems: originalItems,
                didMutate: true
            )
            needsDisplay = true
        }
    }

    public override func mouseUp(with event: NSEvent) {
        defer {
            dragMode = .none
            updateCursor(for: currentMousePoint)
        }

        switch dragMode {
        case .creatingSelection(_, let canCancelOnClick):
            if let rect = selectionRect, rect.width >= 6, rect.height >= 6 {
                hasCommittedSelection = true
                toolbarModel.statusMessage = nil
                positionToolbar()
                needsDisplay = true
            } else if canCancelOnClick {
                selectionRect = nil
                hasCommittedSelection = false
                onCancel?()
            } else {
                selectionRect = nil
                hasCommittedSelection = false
                needsDisplay = true
            }

        case .pendingOutsideClickOrReselect:
            onCancel?()

        case .movingSelection, .resizingSelection:
            positionToolbar()
            needsDisplay = true

        case .drawingAnnotation(let startedOutsideSelection):
            if let draft = inProgressAnnotation {
                let isSignificant: Bool
                switch draft.tool {
                case .freehand, .highlighter:
                    isSignificant = draft.points.count >= 2
                default:
                    isSignificant = hypot(draft.end.x - draft.start.x, draft.end.y - draft.start.y) >= 3
                }
                if isSignificant {
                    pushUndoSnapshot(annotations)
                    annotations.append(draft)
                    syncToolbarState()
                } else if startedOutsideSelection {
                    inProgressAnnotation = nil
                    onCancel?()
                    return
                }
            }
            inProgressAnnotation = nil
            needsDisplay = true

        case .movingAnnotations(_, let clickedID, let narrowOnSimpleClick, _, _, let didMutate):
            if !didMutate && narrowOnSimpleClick {
                selectedAnnotationIDs = [clickedID]
                if let item = annotations.first(where: { $0.id == clickedID }) {
                    toolbarModel.selectedColor = item.color
                    toolbarModel.lineWidth = item.lineWidth
                }
                syncToolbarState()
            } else if didMutate {
                syncToolbarState()
            }
            needsDisplay = true

        case .editingAnnotationHandle(_, _, _, let didMutate),
             .transformingAnnotationGroup(_, _, _, _, let didMutate):
            if didMutate {
                syncToolbarState()
            }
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

        // Undo / Redo / Select All
        if mods.contains(.command), let chars = event.charactersIgnoringModifiers?.lowercased() {
            if chars == "z" {
                if mods.contains(.shift) {
                    redoAnnotation()
                } else {
                    undoAnnotation()
                }
                return
            }
            if chars == "a" && toolbarModel.selectedTool == .select && !annotations.isEmpty {
                selectedAnnotationIDs = Set(annotations.map(\.id))
                syncToolbarState()
                updateCursor(for: currentMousePoint)
                needsDisplay = true
                return
            }
        }

        // Escape: cancel
        if event.keyCode == 53 {
            onCancel?()
            return
        }

        // Delete / Forward Delete removes all selected annotations.
        if event.keyCode == 51 || event.keyCode == 117 {
            if !selectedAnnotationIDs.isEmpty {
                deleteSelectedAnnotations()
                return
            }
        }

        // Enter / Return: confirm screenshot
        if event.keyCode == 36 || event.keyCode == 76 {
            confirmScreenshot()
            return
        }

        // Arrow keys nudge selected annotations (or selection rectangle) by 1pt, or 10pt with Shift.
        let step: CGFloat = mods.contains(.shift) ? 10 : 1
        if toolbarModel.selectedTool == .select && !selectedAnnotationIDs.isEmpty {
            var dx: CGFloat = 0
            var dy: CGFloat = 0
            var handledArrow = true
            switch event.keyCode {
            case 123: dx = -step // Left
            case 124: dx = step  // Right
            case 126: dy = -step // Up
            case 125: dy = step  // Down
            default: handledArrow = false
            }
            if handledArrow {
                pushUndoSnapshot(annotations)
                for idx in annotations.indices where selectedAnnotationIDs.contains(annotations[idx].id) {
                    annotations[idx].translate(dx: dx, dy: dy)
                }
                syncToolbarState()
                needsDisplay = true
                return
            }
        }

        if hasCommittedSelection, let rect = selectionRect {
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

        // Drawing tool shortcuts: A, F, R, C, T, L, H, B, N, S (re-pressing active tool toggles back to Select / Edit)
        if let tool = AnnotationTool.tool(forKey: keyChar) {
            selectOrToggleTool(tool)
            return
        }
    }

    // MARK: - Inline Text Input

    private func beginTextEntry(at point: CGPoint, editingItem: AnnotationItem? = nil) {
        commitActiveTextFieldIfNeeded()

        let effectiveLineWidth = editingItem?.lineWidth ?? toolbarModel.lineWidth
        let effectiveColor = editingItem?.color ?? toolbarModel.selectedColor
        let fontSize = editingItem.map { max(16.0, $0.fontSize) } ?? max(16.0, effectiveLineWidth * 5.2)
        let fieldWidth = min(280.0, max(140.0, bounds.width - 16.0))
        let fieldHeight = fontSize + 14.0
        let fieldX = max(8.0, min(point.x, bounds.width - fieldWidth - 8.0))
        let fieldY = max(8.0, min(point.y - 4.0, bounds.height - fieldHeight - 8.0))
        let field = NSTextField(frame: CGRect(x: fieldX, y: fieldY, width: fieldWidth, height: fieldHeight))
        field.isBordered = false
        field.drawsBackground = true
        field.backgroundColor = NSColor.black.withAlphaComponent(0.35)
        field.wantsLayer = true
        field.layer?.cornerRadius = 5
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        field.textColor = NSColor(
            red: effectiveColor.red,
            green: effectiveColor.green,
            blue: effectiveColor.blue,
            alpha: 1.0
        )
        field.placeholderString = "Type text… (Enter to place)"
        field.stringValue = editingItem?.text ?? ""
        field.delegate = self

        addSubview(field)
        editingExistingTextID = editingItem?.id
        activeTextField = field
        activeTextOrigin = CGPoint(x: fieldX, y: fieldY + 4.0)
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
        let editingID = editingExistingTextID
        field.removeFromSuperview()
        activeTextField = nil
        editingExistingTextID = nil
        window?.makeFirstResponder(self)

        if let editingID, let idx = annotations.firstIndex(where: { $0.id == editingID }) {
            if text.isEmpty {
                pushUndoSnapshot(annotations)
                annotations.remove(at: idx)
                selectedAnnotationIDs.remove(editingID)
                syncToolbarState()
                needsDisplay = true
            } else if annotations[idx].text != text {
                pushUndoSnapshot(annotations)
                annotations[idx].text = text
                syncToolbarState()
                needsDisplay = true
            }
            return
        }

        if !text.isEmpty {
            pushUndoSnapshot(annotations)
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
            syncToolbarState()
            needsDisplay = true
        }
    }

    private func cancelActiveTextField() {
        activeTextField?.removeFromSuperview()
        activeTextField = nil
        editingExistingTextID = nil
        window?.makeFirstResponder(self)
    }

    // MARK: - Actions

    private func selectOrToggleTool(_ tool: AnnotationTool) {
        commitActiveTextFieldIfNeeded()
        let nextTool = tool.toggled(from: toolbarModel.selectedTool)
        toolbarModel.selectedTool = nextTool
        if nextTool != .select {
            selectedAnnotationIDs.removeAll()
        }
        syncToolbarState()
        updateCursor(for: currentMousePoint)
        needsDisplay = true
    }

    private func applySelectedColorToSelectionIfNeeded(_ color: AnnotationColor) {
        guard !selectedAnnotationIDs.isEmpty else { return }
        let anyDiffers = annotations.contains { selectedAnnotationIDs.contains($0.id) && $0.color != color }
        guard anyDiffers else { return }
        pushUndoSnapshot(annotations)
        for idx in annotations.indices where selectedAnnotationIDs.contains(annotations[idx].id) {
            annotations[idx].color = color
        }
        syncToolbarState()
        needsDisplay = true
    }

    private func handleStrokeEditingChanged(_ editing: Bool) {
        if editing {
            if strokeEditUndoSnapshot == nil, !selectedAnnotationIDs.isEmpty {
                strokeEditUndoSnapshot = annotations
            }
        } else {
            if let snapshot = strokeEditUndoSnapshot {
                if snapshot != annotations {
                    pushUndoSnapshot(snapshot)
                    syncToolbarState()
                }
                strokeEditUndoSnapshot = nil
            }
        }
    }

    private func applyStrokeWidthToSelectionIfNeeded(_ width: Double) {
        guard !selectedAnnotationIDs.isEmpty else { return }
        if strokeEditUndoSnapshot == nil {
            strokeEditUndoSnapshot = annotations
        }
        for idx in annotations.indices where selectedAnnotationIDs.contains(annotations[idx].id) {
            annotations[idx].lineWidth = width
            if annotations[idx].tool == .text {
                annotations[idx].fontSize = max(16.0, width * 5.2)
            }
        }
        needsDisplay = true
    }

    private func pushUndoSnapshot(_ snapshot: [AnnotationItem]) {
        undoSnapshots.append(snapshot)
        if undoSnapshots.count > 100 {
            undoSnapshots.removeFirst(undoSnapshots.count - 100)
        }
        redoSnapshots.removeAll()
    }

    private func recomputeNextStepNumber() {
        let maxStep = annotations.filter { $0.tool == .step }.map(\.stepNumber).max() ?? 0
        nextStepNumber = maxStep + 1
    }

    private func deleteSelectedAnnotations() {
        guard !selectedAnnotationIDs.isEmpty else { return }
        pushUndoSnapshot(annotations)
        annotations.removeAll { selectedAnnotationIDs.contains($0.id) }
        selectedAnnotationIDs.removeAll()
        recomputeNextStepNumber()
        syncToolbarState()
        updateCursor(for: currentMousePoint)
        needsDisplay = true
    }

    private func undoAnnotation() {
        guard let previous = undoSnapshots.popLast() else { return }
        redoSnapshots.append(annotations)
        annotations = previous
        selectedAnnotationIDs.formIntersection(Set(annotations.map(\.id)))
        recomputeNextStepNumber()
        syncToolbarState()
        needsDisplay = true
    }

    private func redoAnnotation() {
        guard let next = redoSnapshots.popLast() else { return }
        undoSnapshots.append(annotations)
        annotations = next
        selectedAnnotationIDs.formIntersection(Set(annotations.map(\.id)))
        recomputeNextStepNumber()
        syncToolbarState()
        needsDisplay = true
    }

    private func clearAnnotations() {
        guard !annotations.isEmpty else { return }
        pushUndoSnapshot(annotations)
        annotations.removeAll()
        selectedAnnotationIDs.removeAll()
        recomputeNextStepNumber()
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
