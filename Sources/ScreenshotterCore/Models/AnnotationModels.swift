import Foundation
import CoreGraphics

public enum AnnotationTool: String, CaseIterable, Identifiable, Codable, Sendable {
    case select
    case arrow
    case freehand
    case rectangle
    case circle
    case line
    case text
    case highlighter
    case blur
    case step

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .select: return "Select / Edit"
        case .arrow: return "Arrow"
        case .freehand: return "Freehand"
        case .rectangle: return "Rectangle"
        case .circle: return "Circle"
        case .line: return "Line"
        case .text: return "Text"
        case .highlighter: return "Highlighter"
        case .blur: return "Pixelate"
        case .step: return "Step Number"
        }
    }

    /// Single-key shortcut while annotating. Note: G (GIF) and V (Video) are strictly reserved.
    public var shortcutKey: Character {
        switch self {
        case .select: return "s"
        case .arrow: return "a"
        case .freehand: return "f"
        case .rectangle: return "r"
        case .circle: return "c"
        case .line: return "l"
        case .text: return "t"
        case .highlighter: return "h"
        case .blur: return "b"
        case .step: return "n"
        }
    }

    public var shortcutDisplay: String {
        String(shortcutKey).uppercased()
    }

    public var symbolName: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .freehand: return "pencil.tip"
        case .rectangle: return "rectangle"
        case .circle: return "circle"
        case .line: return "line.diagonal"
        case .text: return "textformat"
        case .highlighter: return "highlighter"
        case .blur: return "checkerboard.rectangle"
        case .step: return "1.circle.fill"
        }
    }

    public static func tool(forKey character: Character) -> AnnotationTool? {
        let lower = Character(String(character).lowercased())
        // G and V are explicitly reserved for GIF and Video recording.
        if lower == "g" || lower == "v" {
            return nil
        }
        return Self.allCases.first { $0.shortcutKey == lower }
    }

    /// Toggles back to `.select` when re-selecting an already active drawing tool.
    public func toggled(from current: AnnotationTool) -> AnnotationTool {
        if self != .select && current == self {
            return .select
        }
        return self
    }
}

public struct AnnotationColor: Codable, Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public var cgColor: CGColor {
        CGColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    public static let red = AnnotationColor(red: 1.0, green: 0.23, blue: 0.19)
    public static let orange = AnnotationColor(red: 1.0, green: 0.58, blue: 0.0)
    public static let yellow = AnnotationColor(red: 1.0, green: 0.84, blue: 0.04)
    public static let green = AnnotationColor(red: 0.19, green: 0.82, blue: 0.35)
    public static let blue = AnnotationColor(red: 0.04, green: 0.52, blue: 1.0)
    public static let purple = AnnotationColor(red: 0.69, green: 0.32, blue: 0.87)
    public static let white = AnnotationColor(red: 1.0, green: 1.0, blue: 1.0)
    public static let black = AnnotationColor(red: 0.08, green: 0.08, blue: 0.10)

    public static let palette: [AnnotationColor] = [
        .red, .orange, .yellow, .green, .blue, .purple, .white, .black
    ]
}

public struct AnnotationPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(_ point: CGPoint) {
        self.x = point.x
        self.y = point.y
    }

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }
}

public enum AnnotationHandle: Equatable, Sendable {
    case start
    case end
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
}

public struct AnnotationItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var tool: AnnotationTool
    public var color: AnnotationColor
    public var lineWidth: Double
    public var start: AnnotationPoint
    public var end: AnnotationPoint
    public var points: [AnnotationPoint]
    public var text: String
    public var fontSize: Double
    public var stepNumber: Int

    public init(
        id: UUID = UUID(),
        tool: AnnotationTool,
        color: AnnotationColor,
        lineWidth: Double = 3.5,
        start: CGPoint = .zero,
        end: CGPoint = .zero,
        points: [CGPoint] = [],
        text: String = "",
        fontSize: Double = 20,
        stepNumber: Int = 1
    ) {
        self.id = id
        self.tool = tool
        self.color = color
        self.lineWidth = lineWidth
        self.start = AnnotationPoint(start)
        self.end = AnnotationPoint(end)
        self.points = points.map { AnnotationPoint($0) }
        self.text = text
        self.fontSize = fontSize
        self.stepNumber = stepNumber
    }

    public var boundingRect: CGRect {
        let minX = min(start.x, end.x)
        let minY = min(start.y, end.y)
        let maxX = max(start.x, end.x)
        let maxY = max(start.y, end.y)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    public var editableHandles: [AnnotationHandle] {
        switch tool {
        case .arrow, .line:
            return [.start, .end]
        case .rectangle, .circle, .blur:
            return [.topLeft, .topRight, .bottomLeft, .bottomRight]
        case .freehand, .highlighter, .text, .step, .select:
            return []
        }
    }

    public func handlePoint(for handle: AnnotationHandle) -> CGPoint {
        let rect = boundingRect
        switch handle {
        case .start:
            return start.cgPoint
        case .end:
            return end.cgPoint
        case .topLeft:
            return CGPoint(x: rect.minX, y: rect.minY)
        case .topRight:
            return CGPoint(x: rect.maxX, y: rect.minY)
        case .bottomLeft:
            return CGPoint(x: rect.minX, y: rect.maxY)
        case .bottomRight:
            return CGPoint(x: rect.maxX, y: rect.maxY)
        }
    }

    public func hitTestHandle(at point: CGPoint, tolerance: CGFloat = 10.0) -> AnnotationHandle? {
        var bestHandle: AnnotationHandle?
        var bestDist = tolerance
        for handle in editableHandles {
            let hp = handlePoint(for: handle)
            let d = hypot(point.x - hp.x, point.y - hp.y)
            if d <= bestDist {
                bestDist = d
                bestHandle = handle
            }
        }
        return bestHandle
    }

    public func visualBounds(textSizeProvider: ((String, Double) -> CGSize)? = nil) -> CGRect {
        switch tool {
        case .arrow, .line:
            let pad = max(6.0, lineWidth)
            return boundingRect.insetBy(dx: -pad, dy: -pad)
        case .rectangle, .circle, .blur:
            return boundingRect
        case .step:
            let r = max(13.0, lineWidth * 3.8)
            return CGRect(x: start.x - r, y: start.y - r, width: r * 2, height: r * 2)
        case .text:
            let effectiveFontSize = max(12.0, fontSize)
            let size: CGSize
            if let textSizeProvider {
                size = textSizeProvider(text, effectiveFontSize)
            } else {
                let lines = text.components(separatedBy: .newlines)
                let maxChars = max(1, lines.map(\.count).max() ?? 1)
                size = CGSize(
                    width: CGFloat(maxChars) * effectiveFontSize * 0.62,
                    height: CGFloat(max(1, lines.count)) * effectiveFontSize * 1.28
                )
            }
            return CGRect(origin: start.cgPoint, size: size)
        case .freehand, .highlighter:
            let rect: CGRect
            if points.isEmpty {
                rect = boundingRect
            } else {
                var minX = CGFloat.infinity
                var minY = CGFloat.infinity
                var maxX = -CGFloat.infinity
                var maxY = -CGFloat.infinity
                for pt in points {
                    minX = min(minX, pt.x)
                    minY = min(minY, pt.y)
                    maxX = max(maxX, pt.x)
                    maxY = max(maxY, pt.y)
                }
                rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            }
            let pad = tool == .highlighter ? max(14.0, lineWidth * 4.5) * 0.5 : max(4.0, lineWidth * 0.5)
            return rect.insetBy(dx: -pad, dy: -pad)
        case .select:
            return .zero
        }
    }

    public func hitTest(point: CGPoint, textSizeProvider: ((String, Double) -> CGSize)? = nil) -> Bool {
        switch tool {
        case .arrow, .line:
            let tol = max(10.0, lineWidth * 0.75 + 6.0)
            return Self.distanceFromPoint(point, toSegment: start.cgPoint, end.cgPoint) <= tol
        case .freehand, .highlighter:
            guard !points.isEmpty else { return false }
            let halfWidth = tool == .highlighter ? max(14.0, lineWidth * 4.5) * 0.5 : lineWidth * 0.5
            let tol = halfWidth + 7.0
            if points.count == 1 {
                return hypot(point.x - points[0].x, point.y - points[0].y) <= tol
            }
            for i in 0..<(points.count - 1) {
                if Self.distanceFromPoint(point, toSegment: points[i].cgPoint, points[i + 1].cgPoint) <= tol {
                    return true
                }
            }
            return false
        case .rectangle:
            let rect = boundingRect
            let pad = max(10.0, lineWidth * 0.5 + 6.0)
            let outer = rect.insetBy(dx: -pad, dy: -pad)
            guard outer.contains(point) else { return false }
            let inner = rect.insetBy(dx: pad, dy: pad)
            if inner.isNull || inner.width <= 0 || inner.height <= 0 {
                return true
            }
            return !inner.contains(point)
        case .circle:
            let rect = boundingRect
            let pad = max(10.0, lineWidth * 0.5 + 6.0)
            let outer = rect.insetBy(dx: -pad, dy: -pad)
            guard outer.contains(point) else { return false }
            let rx = rect.width * 0.5
            let ry = rect.height * 0.5
            if min(rx, ry) < 14.0 {
                return true
            }
            let dx = point.x - rect.midX
            let dy = point.y - rect.midY
            let outerRx = rx + pad
            let outerRy = ry + pad
            let outerNorm = (dx * dx) / (outerRx * outerRx) + (dy * dy) / (outerRy * outerRy)
            guard outerNorm <= 1.0 else { return false }
            let innerRx = rx - pad
            let innerRy = ry - pad
            if innerRx <= 0 || innerRy <= 0 {
                return true
            }
            let innerNorm = (dx * dx) / (innerRx * innerRx) + (dy * dy) / (innerRy * innerRy)
            return innerNorm >= 1.0
        case .blur:
            return boundingRect.insetBy(dx: -4, dy: -4).contains(point)
        case .step:
            let r = max(13.0, lineWidth * 3.8)
            return hypot(point.x - start.x, point.y - start.y) <= r + 6.0
        case .text:
            return visualBounds(textSizeProvider: textSizeProvider).insetBy(dx: -6, dy: -6).contains(point)
        case .select:
            return false
        }
    }

    public mutating func translate(dx: CGFloat, dy: CGFloat) {
        start.x += dx
        start.y += dy
        end.x += dx
        end.y += dy
        for i in points.indices {
            points[i].x += dx
            points[i].y += dy
        }
    }

    public mutating func applyHandleDrag(
        handle: AnnotationHandle,
        to point: CGPoint,
        original: AnnotationItem,
        shiftHeld: Bool = false
    ) {
        switch tool {
        case .arrow, .line:
            switch handle {
            case .start:
                let anchor = original.end.cgPoint
                let target = shiftHeld ? Self.snappedAnglePoint(from: anchor, to: point) : point
                start = AnnotationPoint(target)
                end = AnnotationPoint(anchor)
            case .end:
                let anchor = original.start.cgPoint
                let target = shiftHeld ? Self.snappedAnglePoint(from: anchor, to: point) : point
                start = AnnotationPoint(anchor)
                end = AnnotationPoint(target)
            default:
                break
            }
        case .rectangle, .circle, .blur:
            let origRect = original.boundingRect
            let anchor: CGPoint
            switch handle {
            case .topLeft:
                anchor = CGPoint(x: origRect.maxX, y: origRect.maxY)
            case .topRight:
                anchor = CGPoint(x: origRect.minX, y: origRect.maxY)
            case .bottomLeft:
                anchor = CGPoint(x: origRect.maxX, y: origRect.minY)
            case .bottomRight:
                anchor = CGPoint(x: origRect.minX, y: origRect.minY)
            case .start, .end:
                return
            }
            let target: CGPoint
            if shiftHeld {
                let dx = point.x - anchor.x
                let dy = point.y - anchor.y
                let side = max(abs(dx), abs(dy))
                target = CGPoint(
                    x: anchor.x + (dx >= 0 ? side : -side),
                    y: anchor.y + (dy >= 0 ? side : -side)
                )
            } else {
                target = point
            }
            start = AnnotationPoint(anchor)
            end = AnnotationPoint(target)
        default:
            break
        }
    }

    public static func groupBounds(
        of items: [AnnotationItem],
        textSizeProvider: ((String, Double) -> CGSize)? = nil
    ) -> CGRect? {
        guard let first = items.first else { return nil }
        var combined = first.visualBounds(textSizeProvider: textSizeProvider)
        for item in items.dropFirst() {
            combined = combined.union(item.visualBounds(textSizeProvider: textSizeProvider))
        }
        return combined
    }

    public static func resizedGroupBounds(
        from originalBounds: CGRect,
        handle: AnnotationHandle,
        to point: CGPoint,
        shiftHeld: Bool = false,
        minSize: CGFloat = 12.0
    ) -> CGRect {
        let anchor: CGPoint
        let rawW: CGFloat
        let rawH: CGFloat

        switch handle {
        case .topLeft:
            anchor = CGPoint(x: originalBounds.maxX, y: originalBounds.maxY)
            rawW = anchor.x - point.x
            rawH = anchor.y - point.y
        case .topRight:
            anchor = CGPoint(x: originalBounds.minX, y: originalBounds.maxY)
            rawW = point.x - anchor.x
            rawH = anchor.y - point.y
        case .bottomLeft:
            anchor = CGPoint(x: originalBounds.maxX, y: originalBounds.minY)
            rawW = anchor.x - point.x
            rawH = point.y - anchor.y
        case .bottomRight:
            anchor = CGPoint(x: originalBounds.minX, y: originalBounds.minY)
            rawW = point.x - anchor.x
            rawH = point.y - anchor.y
        case .start, .end:
            return originalBounds
        }

        let clampedW = max(minSize, rawW)
        let clampedH = max(minSize, rawH)

        let newWidth: CGFloat
        let newHeight: CGFloat
        if shiftHeld {
            let origW = max(1.0, originalBounds.width)
            let origH = max(1.0, originalBounds.height)
            let minScale = max(minSize / origW, minSize / origH)
            let scale = max(minScale, max(clampedW / origW, clampedH / origH))
            newWidth = origW * scale
            newHeight = origH * scale
        } else {
            newWidth = clampedW
            newHeight = clampedH
        }

        switch handle {
        case .topLeft:
            return CGRect(x: anchor.x - newWidth, y: anchor.y - newHeight, width: newWidth, height: newHeight)
        case .topRight:
            return CGRect(x: anchor.x, y: anchor.y - newHeight, width: newWidth, height: newHeight)
        case .bottomLeft:
            return CGRect(x: anchor.x - newWidth, y: anchor.y, width: newWidth, height: newHeight)
        case .bottomRight:
            return CGRect(x: anchor.x, y: anchor.y, width: newWidth, height: newHeight)
        case .start, .end:
            return originalBounds
        }
    }

    public mutating func applyGroupTransform(
        from originalGroupBounds: CGRect,
        to newGroupBounds: CGRect,
        original: AnnotationItem
    ) {
        let origW = max(0.001, originalGroupBounds.width)
        let origH = max(0.001, originalGroupBounds.height)
        let scaleX = newGroupBounds.width / origW
        let scaleY = newGroupBounds.height / origH

        func mapPoint(_ pt: AnnotationPoint) -> AnnotationPoint {
            let nx = (pt.x - originalGroupBounds.minX) / origW
            let ny = (pt.y - originalGroupBounds.minY) / origH
            return AnnotationPoint(
                x: newGroupBounds.minX + nx * newGroupBounds.width,
                y: newGroupBounds.minY + ny * newGroupBounds.height
            )
        }

        start = mapPoint(original.start)
        end = mapPoint(original.end)
        points = original.points.map(mapPoint)

        if tool == .text {
            let avgScale = (scaleX + scaleY) * 0.5
            fontSize = min(160.0, max(10.0, original.fontSize * avgScale))
        }
    }

    private static func snappedAnglePoint(from anchor: CGPoint, to point: CGPoint) -> CGPoint {
        let dx = point.x - anchor.x
        let dy = point.y - anchor.y
        let angle = atan2(dy, dx)
        let snapped = (angle / (.pi / 4)).rounded() * (.pi / 4)
        let dist = hypot(dx, dy)
        return CGPoint(x: anchor.x + cos(snapped) * dist, y: anchor.y + sin(snapped) * dist)
    }

    private static func distanceFromPoint(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let abX = b.x - a.x
        let abY = b.y - a.y
        let lenSq = abX * abX + abY * abY
        if lenSq <= 0.0001 {
            return hypot(p.x - a.x, p.y - a.y)
        }
        let t = max(0, min(1, ((p.x - a.x) * abX + (p.y - a.y) * abY) / lenSq))
        let projX = a.x + t * abX
        let projY = a.y + t * abY
        return hypot(p.x - projX, p.y - projY)
    }
}
