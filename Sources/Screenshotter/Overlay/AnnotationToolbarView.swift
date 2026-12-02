import SwiftUI
import ScreenshotterCore

@MainActor
public final class AnnotationToolbarModel: ObservableObject {
    @Published public var selectedTool: AnnotationTool = .select
    @Published public var selectedColor: AnnotationColor = .red
    @Published public var lineWidth: Double = 3.5
    @Published public var canUndo: Bool = false
    @Published public var canRedo: Bool = false
    @Published public var hasAnnotations: Bool = false
    @Published public var selectedAnnotationCount: Int = 0
    @Published public var isAdjustingStroke: Bool = false
    @Published public var statusMessage: String?

    public var hasSelectedAnnotation: Bool {
        selectedAnnotationCount > 0
    }

    public var onSelectTool: ((AnnotationTool) -> Void)?
    public var onSelectColor: ((AnnotationColor) -> Void)?
    public var onStrokeWidthChanged: ((Double) -> Void)?
    public var onStrokeEditingChanged: ((Bool) -> Void)?
    public var onStrokePreviewChanged: (() -> Void)?
    public var onUndo: (() -> Void)?
    public var onRedo: (() -> Void)?
    public var onClear: (() -> Void)?
    public var onDeleteOrClear: (() -> Void)?
    public var onStartGif: (() -> Void)?
    public var onStartVideo: (() -> Void)?
    public var onConfirm: (() -> Void)?
    public var onCancel: (() -> Void)?

    public init() {}
}

public struct AnnotationToolbarView: View {
    @ObservedObject var model: AnnotationToolbarModel

    public init(model: AnnotationToolbarModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 6) {
            if let message = model.statusMessage {
                Text(message)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.95))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.78), in: Capsule())
            }

            HStack(spacing: 6) {
                // Drawing tools
                HStack(spacing: 2) {
                    ForEach(AnnotationTool.allCases) { tool in
                        ToolButton(
                            tool: tool,
                            isSelected: model.selectedTool == tool
                        ) {
                            model.onSelectTool?(tool)
                        }
                    }
                }

                toolbarDivider

                // Color swatches
                HStack(spacing: 5) {
                    ForEach(AnnotationColor.palette, id: \.self) { swatch in
                        Button {
                            model.selectedColor = swatch
                            model.onSelectColor?(swatch)
                        } label: {
                            Circle()
                                .fill(Color(red: swatch.red, green: swatch.green, blue: swatch.blue))
                                .frame(width: 15, height: 15)
                                .overlay(
                                    Circle()
                                        .strokeBorder(
                                            model.selectedColor == swatch ? Color.white : Color.white.opacity(0.28),
                                            lineWidth: model.selectedColor == swatch ? 2 : 0.8
                                        )
                                )
                                .scaleEffect(model.selectedColor == swatch ? 1.15 : 1.0)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 2)

                toolbarDivider

                // Stroke size slider with inline actual-size dot preview
                HStack(spacing: 6) {
                    let isDarkSwatch = (model.selectedColor.red * 0.299 + model.selectedColor.green * 0.587 + model.selectedColor.blue * 0.114) < 0.25
                    ZStack {
                        Circle()
                            .fill(Color(red: model.selectedColor.red, green: model.selectedColor.green, blue: model.selectedColor.blue))
                            .frame(width: CGFloat(model.lineWidth), height: CGFloat(model.lineWidth))
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white.opacity(isDarkSwatch ? 0.55 : 0.0), lineWidth: 0.75)
                            )
                    }
                    .frame(width: 24, height: 24)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .help("Stroke size preview (\(String(format: "%.1f", model.lineWidth)) pt)")

                    StrokeSizeSlider(
                        value: Binding(
                            get: { model.lineWidth },
                            set: { newValue in
                                model.lineWidth = newValue
                                model.onStrokeWidthChanged?(newValue)
                                model.onStrokePreviewChanged?()
                            }
                        ),
                        range: 1.5...16.0,
                        step: 0.5,
                        onEditingChanged: { editing in
                            model.isAdjustingStroke = editing
                            model.onStrokeEditingChanged?(editing)
                            model.onStrokePreviewChanged?()
                        }
                    )
                    .frame(width: 78, height: 24)
                    .help("Drag to adjust stroke size")

                    Text(String(format: "%.0fpt", model.lineWidth))
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.82))
                        .frame(width: 28, alignment: .trailing)
                }

                toolbarDivider

                // Undo / Redo / Clear
                HStack(spacing: 2) {
                    IconActionButton(symbol: "arrow.uturn.backward", help: "Undo (⌘Z)", disabled: !model.canUndo) {
                        model.onUndo?()
                    }
                    IconActionButton(symbol: "arrow.uturn.forward", help: "Redo (⇧⌘Z)", disabled: !model.canRedo) {
                        model.onRedo?()
                    }
                    IconActionButton(
                        symbol: "trash",
                        help: model.selectedAnnotationCount > 1
                            ? "Delete \(model.selectedAnnotationCount) Selected (⌫)"
                            : (model.hasSelectedAnnotation ? "Delete Selected (⌫)" : "Clear Annotations"),
                        disabled: !model.hasSelectedAnnotation && !model.hasAnnotations,
                        tint: model.hasSelectedAnnotation ? Color.red.opacity(0.92) : nil
                    ) {
                        model.onDeleteOrClear?()
                    }
                }

                toolbarDivider

                // GIF & Video recording triggers (G / V)
                HStack(spacing: 4) {
                    RecordingTriggerButton(title: "GIF", keyHint: "G", tint: .purple) {
                        model.onStartGif?()
                    }
                    RecordingTriggerButton(title: "Video", keyHint: "V", tint: .red) {
                        model.onStartVideo?()
                    }
                }

                toolbarDivider

                // Confirm & Cancel
                HStack(spacing: 4) {
                    Button {
                        model.onConfirm?()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                            Text("Capture")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Confirm Screenshot (Enter or Right-Click)")

                    Button {
                        model.onCancel?()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Cancel (Esc)")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(nsColor: NSColor(white: 0.11, alpha: 0.88)))
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                }
            )
            .shadow(color: .black.opacity(0.38), radius: 14, x: 0, y: 6)
        }
        .fixedSize()
    }

    private var toolbarDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 1, height: 20)
            .padding(.horizontal, 2)
    }
}

private struct ToolButton: View {
    let tool: AnnotationTool
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: tool.symbolName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.78))
                    .frame(width: 28, height: 28)

                Text(tool.shortcutDisplay)
                    .font(.system(size: 7.5, weight: .bold, design: .rounded))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.95) : Color.white.opacity(0.48))
                    .padding(.trailing, 2)
                    .padding(.bottom, 1)
            }
            .background(
                isSelected ? Color.accentColor.opacity(0.88) : Color.clear,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .help("\(tool.displayName) (\(tool.shortcutDisplay))")
    }
}

private struct IconActionButton: View {
    let symbol: String
    let help: String
    let disabled: Bool
    var tint: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(disabled ? Color.white.opacity(0.28) : (tint ?? Color.white.opacity(0.82)))
                .frame(width: 26, height: 26)
                .background(
                    (tint != nil && !disabled ? tint!.opacity(0.18) : Color.white.opacity(disabled ? 0.0 : 0.08)),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
    }
}

private struct RecordingTriggerButton: View {
    let title: String
    let keyHint: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Circle()
                    .fill(tint)
                    .frame(width: 6.5, height: 6.5)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                Text(keyHint)
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 3.5))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(tint.opacity(0.22), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(tint.opacity(0.45), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
        .help("Record \(title) (\(keyHint))")
    }
}

private struct StrokeSizeSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let onEditingChanged: (Bool) -> Void

    private var fraction: Double {
        let span = max(0.001, range.upperBound - range.lowerBound)
        return min(1, max(0, (value - range.lowerBound) / span))
    }

    var body: some View {
        GeometryReader { geo in
            let thumbSize: CGFloat = 12
            let trackWidth = max(1, geo.size.width - thumbSize)
            let thumbCenterX = thumbSize / 2 + trackWidth * fraction

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.18))
                    .frame(height: 4)
                    .padding(.horizontal, thumbSize / 2)

                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: max(4, trackWidth * fraction), height: 4)
                    .padding(.leading, thumbSize / 2)

                Circle()
                    .fill(Color.white)
                    .frame(width: thumbSize, height: thumbSize)
                    .shadow(color: .black.opacity(0.35), radius: 2, x: 0, y: 1)
                    .position(x: thumbCenterX, y: geo.size.height / 2)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        onEditingChanged(true)
                        let usable = max(1, geo.size.width - thumbSize)
                        let normalized = min(1, max(0, (drag.location.x - thumbSize / 2) / usable))
                        let raw = range.lowerBound + normalized * (range.upperBound - range.lowerBound)
                        let stepped = (raw / step).rounded() * step
                        value = min(range.upperBound, max(range.lowerBound, stepped))
                    }
                    .onEnded { _ in
                        onEditingChanged(false)
                    }
            )
        }
    }
}
