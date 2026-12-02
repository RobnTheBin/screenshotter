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
        case .select: return "Adjust Area"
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
}
