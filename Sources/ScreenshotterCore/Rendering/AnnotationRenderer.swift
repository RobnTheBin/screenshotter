import Foundation
import CoreGraphics
import CoreImage
import CoreText

public struct AnnotationRenderer: Sendable {
    public init() {}

    /// Renders a list of annotations into a flipped (top-left origin) CGContext.
    /// - Parameters:
    ///   - annotations: Annotations in top-left screen-overlay point coordinates.
    ///   - context: Target CGContext already configured with a top-left origin coordinate system.
    ///   - backdropImage: Optional full-screen CGImage used by the pixelate/blur redaction tool.
    ///   - backdropPointSize: Logical point size of `backdropImage` (matching screen.frame.size).
    public func draw(
        annotations: [AnnotationItem],
        in context: CGContext,
        backdropImage: CGImage? = nil,
        backdropPointSize: CGSize = .zero
    ) {
        for item in annotations {
            draw(
                item: item,
                in: context,
                backdropImage: backdropImage,
                backdropPointSize: backdropPointSize
            )
        }
    }

    public func draw(
        item: AnnotationItem,
        in context: CGContext,
        backdropImage: CGImage? = nil,
        backdropPointSize: CGSize = .zero
    ) {
        context.saveGState()
        defer { context.restoreGState() }

        context.setLineCap(.round)
        context.setLineJoin(.round)

        switch item.tool {
        case .select:
            break
        case .arrow:
            drawArrow(item: item, in: context)
        case .freehand:
            drawFreehand(item: item, in: context)
        case .highlighter:
            drawHighlighter(item: item, in: context)
        case .rectangle:
            drawRectangle(item: item, in: context)
        case .circle:
            drawCircle(item: item, in: context)
        case .line:
            drawLine(item: item, in: context)
        case .text:
            drawText(item: item, in: context)
        case .blur:
            drawPixelate(
                item: item,
                in: context,
                backdropImage: backdropImage,
                backdropPointSize: backdropPointSize
            )
        case .step:
            drawStepBadge(item: item, in: context)
        }
    }

    /// Crops `fullImage` to `selectionRect` (expressed in top-left `canvasPointSize` coordinates)
    /// and composites all `annotations` onto it at full native pixel resolution.
    public func renderCroppedImage(
        fullImage: CGImage,
        canvasPointSize: CGSize,
        selectionRect: CGRect,
        annotations: [AnnotationItem]
    ) -> CGImage? {
        guard canvasPointSize.width > 0, canvasPointSize.height > 0 else { return nil }
        guard selectionRect.width >= 1, selectionRect.height >= 1 else { return nil }

        let scaleX = CGFloat(fullImage.width) / canvasPointSize.width
        let scaleY = CGFloat(fullImage.height) / canvasPointSize.height

        let clampedRect = selectionRect.intersection(CGRect(origin: .zero, size: canvasPointSize))
        guard clampedRect.width >= 1, clampedRect.height >= 1 else { return nil }

        let pixelRect = CGRect(
            x: (clampedRect.minX * scaleX).rounded(),
            y: (clampedRect.minY * scaleY).rounded(),
            width: max(1, (clampedRect.width * scaleX).rounded()),
            height: max(1, (clampedRect.height * scaleY).rounded())
        ).intersection(CGRect(x: 0, y: 0, width: fullImage.width, height: fullImage.height))

        guard pixelRect.width >= 1, pixelRect.height >= 1,
              let cropped = fullImage.cropping(to: pixelRect) else {
            return nil
        }

        if annotations.isEmpty {
            return cropped
        }

        let widthPx = cropped.width
        let heightPx = cropped.height
        let colorSpace = cropped.colorSpace ?? CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: nil,
            width: widthPx,
            height: heightPx,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return cropped
        }

        ctx.interpolationQuality = .high
        // Draw cropped image right-side up in default bottom-left CGContext coordinates.
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: widthPx, height: heightPx))

        // Switch to top-left overlay point coordinates aligned with selectionRect.
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(heightPx))
        ctx.scaleBy(x: scaleX, y: -scaleY)
        ctx.translateBy(x: -clampedRect.minX, y: -clampedRect.minY)

        draw(
            annotations: annotations,
            in: ctx,
            backdropImage: fullImage,
            backdropPointSize: canvasPointSize
        )
        ctx.restoreGState()

        return ctx.makeImage() ?? cropped
    }

    // MARK: - Primitives

    private func applySubtleShadow(in context: CGContext) {
        context.setShadow(
            offset: CGSize(width: 0, height: 1.5),
            blur: 3.0,
            color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.32)
        )
    }

    private func drawArrow(item: AnnotationItem, in context: CGContext) {
        let start = item.start.cgPoint
        let end = item.end.cgPoint
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 2 else { return }

        applySubtleShadow(in: context)

        let angle = atan2(dy, dx)
        let headLength = max(12.0, min(length * 0.45, item.lineWidth * 4.5))
        let headAngle: CGFloat = .pi / 6.5

        // Pull shaft endpoint slightly back so the rounded cap stays neatly inside the arrowhead.
        let shaftEnd = CGPoint(
            x: end.x - cos(angle) * (headLength * 0.65),
            y: end.y - sin(angle) * (headLength * 0.65)
        )

        context.setStrokeColor(item.color.cgColor)
        context.setLineWidth(item.lineWidth)
        context.beginPath()
        context.move(to: start)
        context.addLine(to: shaftEnd)
        context.strokePath()

        let wing1 = CGPoint(
            x: end.x - headLength * cos(angle - headAngle),
            y: end.y - headLength * sin(angle - headAngle)
        )
        let wing2 = CGPoint(
            x: end.x - headLength * cos(angle + headAngle),
            y: end.y - headLength * sin(angle + headAngle)
        )

        context.setFillColor(item.color.cgColor)
        context.beginPath()
        context.move(to: end)
        context.addLine(to: wing1)
        context.addLine(to: wing2)
        context.closePath()
        context.fillPath()
    }

    private func drawFreehand(item: AnnotationItem, in context: CGContext) {
        let pts = item.points.map(\.cgPoint)
        guard !pts.isEmpty else { return }

        applySubtleShadow(in: context)
        context.setStrokeColor(item.color.cgColor)
        context.setLineWidth(item.lineWidth)

        if pts.count == 1 {
            let r = item.lineWidth / 2
            context.setFillColor(item.color.cgColor)
            context.fillEllipse(in: CGRect(x: pts[0].x - r, y: pts[0].y - r, width: r * 2, height: r * 2))
            return
        }

        context.beginPath()
        context.move(to: pts[0])
        if pts.count == 2 {
            context.addLine(to: pts[1])
        } else {
            for i in 1..<(pts.count - 1) {
                let mid = CGPoint(
                    x: (pts[i].x + pts[i + 1].x) * 0.5,
                    y: (pts[i].y + pts[i + 1].y) * 0.5
                )
                context.addQuadCurve(to: mid, control: pts[i])
            }
            context.addLine(to: pts[pts.count - 1])
        }
        context.strokePath()
    }

    private func drawHighlighter(item: AnnotationItem, in context: CGContext) {
        let pts = item.points.map(\.cgPoint)
        guard pts.count >= 2 else { return }

        let highlightColor = CGColor(
            red: item.color.red,
            green: item.color.green,
            blue: item.color.blue,
            alpha: 0.36
        )
        context.setStrokeColor(highlightColor)
        context.setLineWidth(max(14, item.lineWidth * 4.5))
        context.setLineCap(.round)
        context.setLineJoin(.round)

        context.beginPath()
        context.move(to: pts[0])
        for i in 1..<pts.count {
            context.addLine(to: pts[i])
        }
        context.strokePath()
    }

    private func drawRectangle(item: AnnotationItem, in context: CGContext) {
        let rect = item.boundingRect
        guard rect.width >= 1 || rect.height >= 1 else { return }

        applySubtleShadow(in: context)
        context.setStrokeColor(item.color.cgColor)
        context.setLineWidth(item.lineWidth)
        let cornerRadius = min(4.0, min(rect.width, rect.height) * 0.15)
        let path = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        context.addPath(path)
        context.strokePath()
    }

    private func drawCircle(item: AnnotationItem, in context: CGContext) {
        let rect = item.boundingRect
        guard rect.width >= 1 || rect.height >= 1 else { return }

        applySubtleShadow(in: context)
        context.setStrokeColor(item.color.cgColor)
        context.setLineWidth(item.lineWidth)
        context.strokeEllipse(in: rect)
    }

    private func drawLine(item: AnnotationItem, in context: CGContext) {
        applySubtleShadow(in: context)
        context.setStrokeColor(item.color.cgColor)
        context.setLineWidth(item.lineWidth)
        context.beginPath()
        context.move(to: item.start.cgPoint)
        context.addLine(to: item.end.cgPoint)
        context.strokePath()
    }

    private func drawText(item: AnnotationItem, in context: CGContext) {
        guard !item.text.isEmpty else { return }

        let fontSize = AnnotationTextLayout.clampedFontSize(item.fontSize)
        let font = item.textFont
        let lines = AnnotationTextLayout.lines(of: item.text)
        let lineHeight = CGFloat(fontSize) * AnnotationTextLayout.lineHeightMultiplier

        if let background = item.backgroundColor {
            let rect = item.visualBounds()
            let radius = AnnotationTextLayout.backgroundCornerRadius(fontSize: fontSize)
            context.saveGState()
            applySubtleShadow(in: context)
            context.setFillColor(background.cgColor)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
            context.restoreGState()
        } else {
            applySubtleShadow(in: context)
        }

        // Center glyphs vertically within each line box.
        let ascent = CTFontGetAscent(font)
        let descent = CTFontGetDescent(font)
        let baselineOffset = (lineHeight - (ascent + descent)) / 2 + ascent

        for (index, lineText) in lines.enumerated() where !lineText.isEmpty {
            let attributes: [CFString: Any] = [
                kCTFontAttributeName: font,
                kCTForegroundColorAttributeName: item.color.cgColor
            ]
            let attrString = CFAttributedStringCreate(nil, lineText as CFString, attributes as CFDictionary)!
            let ctLine = CTLineCreateWithAttributedString(attrString)

            let origin = CGPoint(
                x: item.start.x,
                y: item.start.y + baselineOffset + CGFloat(index) * lineHeight
            )

            context.saveGState()
            context.translateBy(x: origin.x, y: origin.y)
            // Unflip locally for CoreText baseline drawing.
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(ctLine, context)
            context.restoreGState()
        }
    }

    private func drawPixelate(
        item: AnnotationItem,
        in context: CGContext,
        backdropImage: CGImage?,
        backdropPointSize: CGSize
    ) {
        let rect = item.boundingRect
        guard rect.width >= 2, rect.height >= 2 else { return }

        if let backdropImage, backdropPointSize.width > 0, backdropPointSize.height > 0 {
            let scaleX = CGFloat(backdropImage.width) / backdropPointSize.width
            let scaleY = CGFloat(backdropImage.height) / backdropPointSize.height

            let cropPx = CGRect(
                x: rect.minX * scaleX,
                y: rect.minY * scaleY,
                width: rect.width * scaleX,
                height: rect.height * scaleY
            ).intersection(CGRect(x: 0, y: 0, width: backdropImage.width, height: backdropImage.height))

            if cropPx.width >= 1, cropPx.height >= 1,
               let patch = backdropImage.cropping(to: cropPx) {
                let ciImage = CIImage(cgImage: patch)
                let pixelScale = max(8.0, min(28.0, min(cropPx.width, cropPx.height) * 0.14))
                if let filter = CIFilter(name: "CIPixellate") {
                    filter.setValue(ciImage, forKey: kCIInputImageKey)
                    filter.setValue(pixelScale, forKey: kCIInputScaleKey)
                    filter.setValue(CIVector(x: ciImage.extent.midX, y: ciImage.extent.midY), forKey: kCIInputCenterKey)
                    if let output = filter.outputImage {
                        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
                        if let pixelated = ciContext.createCGImage(output, from: ciImage.extent) {
                            context.saveGState()
                            // Because our CGContext is flipped (top-left origin), drawing a CGImage directly
                            // draws it upside-down unless we locally flip around the rect.
                            context.translateBy(x: rect.minX, y: rect.maxY)
                            context.scaleBy(x: 1, y: -1)
                            context.draw(pixelated, in: CGRect(origin: .zero, size: rect.size))
                            context.restoreGState()
                            return
                        }
                    }
                }
            }
        }

        // Fallback mosaic fill if no backdrop image is available.
        context.setFillColor(CGColor(red: 0.15, green: 0.15, blue: 0.18, alpha: 0.92))
        context.fill(rect)
    }

    private func drawStepBadge(item: AnnotationItem, in context: CGContext) {
        let center = item.start.cgPoint
        let radius = max(13.0, item.lineWidth * 3.8)
        let circleRect = CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        )

        applySubtleShadow(in: context)
        context.setFillColor(item.color.cgColor)
        context.fillEllipse(in: circleRect)

        context.setShadow(offset: .zero, blur: 0, color: nil)
        context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.92))
        context.setLineWidth(2.0)
        context.strokeEllipse(in: circleRect)

        let label = "\(item.stepNumber)"
        let fontSize = radius * 1.05
        let font = CTFontCreateWithName("SFProRounded-Bold" as CFString, fontSize, nil)
        let isLightFill = (item.color.red * 0.299 + item.color.green * 0.587 + item.color.blue * 0.114) > 0.72
        let textColor = isLightFill
            ? CGColor(red: 0.08, green: 0.08, blue: 0.1, alpha: 1)
            : CGColor(red: 1, green: 1, blue: 1, alpha: 1)

        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: textColor
        ]
        let attrStr = CFAttributedStringCreate(nil, label as CFString, attrs as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attrStr)
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)

        context.saveGState()
        context.translateBy(
            x: center.x - bounds.width / 2 - bounds.origin.x,
            y: center.y + bounds.height / 2 + bounds.origin.y
        )
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
    }
}
