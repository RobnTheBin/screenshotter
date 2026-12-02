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
    @Published public var statusMessage: String?

    public var onSelectTool: ((AnnotationTool) -> Void)?
    public var onUndo: (() -> Void)?
    public var onRedo: (() -> Void)?
    public var onClear: (() -> Void)?
    public var onStartGif: (() -> Void)?
    public var onStartVideo: (() -> Void)?
    public var onConfirm: (() -> Void)?
    public var onCancel: (() -> Void)?

    public init() {}
}

public struct AnnotationToolbarView: View {
    @ObservedObject var model: AnnotationToolbarModel

    private let strokePresets: [(label: String, width: Double, dotSize: CGFloat)] = [
        ("Thin", 2.2, 5),
        ("Medium", 4.0, 8),
        ("Thick", 6.5, 11)
    ]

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
                            model.selectedTool = tool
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

                // Stroke widths
                HStack(spacing: 3) {
                    ForEach(strokePresets, id: \.label) { preset in
                        Button {
                            model.lineWidth = preset.width
                        } label: {
                            Circle()
                                .fill(abs(model.lineWidth - preset.width) < 0.8 ? Color.white : Color.white.opacity(0.45))
                                .frame(width: preset.dotSize, height: preset.dotSize)
                                .frame(width: 20, height: 24)
                                .background(
                                    abs(model.lineWidth - preset.width) < 0.8
                                        ? Color.white.opacity(0.18)
                                        : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                        .help("\(preset.label) stroke")
                    }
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
                    IconActionButton(symbol: "trash", help: "Clear Annotations", disabled: !model.hasAnnotations) {
                        model.onClear?()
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
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(disabled ? Color.white.opacity(0.28) : Color.white.opacity(0.82))
                .frame(width: 26, height: 26)
                .background(Color.white.opacity(disabled ? 0.0 : 0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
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
