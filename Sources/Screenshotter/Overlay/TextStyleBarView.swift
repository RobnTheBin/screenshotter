import SwiftUI
import ScreenshotterCore

/// State + callbacks for the floating style bar shown next to the selected / edited text annotation.
@MainActor
public final class TextStyleBarModel: ObservableObject {
    public enum Palette: Equatable {
        case none
        case textColor
        case background
        case font
    }

    @Published public var fontSize: Double = 20
    @Published public var fontWeight: AnnotationFontWeight = .semibold
    @Published public var fontFamily: AnnotationFontFamily = .system
    @Published public var italic: Bool = false
    @Published public var textColor: AnnotationColor = .red
    @Published public var backgroundColor: AnnotationColor?
    @Published public var isEditingText: Bool = false
    @Published public var expandedPalette: Palette = .none {
        didSet { if oldValue != expandedPalette { onLayoutChanged?() } }
    }

    public var onFontSizeChanged: ((Double) -> Void)?
    /// Font size when the current slider drag started (nil when not dragging).
    var sliderDragStartSize: Double?
    /// Slider drag began (true) / ended (false); lets the host fold a drag into one undo step.
    public var onFontSizeEditingChanged: ((Bool) -> Void)?
    public var onFontWeightChanged: ((AnnotationFontWeight) -> Void)?
    public var onFontFamilyChanged: ((AnnotationFontFamily) -> Void)?
    public var onItalicChanged: ((Bool) -> Void)?
    public var onTextColorChanged: ((AnnotationColor) -> Void)?
    public var onBackgroundChanged: ((AnnotationColor?) -> Void)?
    public var onEditText: (() -> Void)?
    /// The size field finished editing; the host should take keyboard focus back.
    public var onSizeFieldFinished: (() -> Void)?
    public var onDelete: (() -> Void)?
    public var onLayoutChanged: (() -> Void)?

    public init() {}

    func setFontSize(_ size: Double) {
        let clamped = AnnotationTextLayout.clampedFontSize((size * 2).rounded() / 2)
        guard clamped != fontSize else { return }
        fontSize = clamped
        onFontSizeChanged?(clamped)
    }
}

public struct TextStyleBarView: View {
    @ObservedObject var model: TextStyleBarModel

    public init(model: TextStyleBarModel) {
        self.model = model
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                fontButton
                weightPicker
                italicButton
                divider
                sizeControl
                divider
                colorButton(
                    help: "Text Color",
                    isOpen: model.expandedPalette == .textColor,
                    palette: .textColor
                ) {
                    Text("A")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .overlay(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(model.textColor.swiftUIColor)
                                .frame(width: 14, height: 3.5)
                                .offset(y: 4)
                        }
                }
                colorButton(
                    help: "Background",
                    isOpen: model.expandedPalette == .background,
                    palette: .background
                ) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(model.backgroundColor?.swiftUIColor ?? Color.clear)
                        .frame(width: 16, height: 14)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.7), lineWidth: 1)
                        )
                        .overlay {
                            if model.backgroundColor == nil {
                                Rectangle()
                                    .fill(Color.red.opacity(0.9))
                                    .frame(width: 1.4, height: 18)
                                    .rotationEffect(.degrees(45))
                            } else {
                                Text("A")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(model.textColor.swiftUIColor)
                            }
                        }
                }
                divider
                if !model.isEditingText {
                    barIconButton(symbol: "character.cursor.ibeam", help: "Edit Text (double-click)") {
                        model.onEditText?()
                    }
                }
                barIconButton(symbol: "trash", help: "Delete Text", tint: Color.red.opacity(0.92)) {
                    model.onDelete?()
                }
            }

            if model.expandedPalette == .font {
                fontGrid
            } else if model.expandedPalette != .none {
                paletteRow
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: NSColor(white: 0.11, alpha: 0.92)))
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
            }
        )
        .shadow(color: .black.opacity(0.35), radius: 10, x: 0, y: 4)
        .fixedSize()
    }

    // MARK: - Sections

    private var fontButton: some View {
        Button {
            model.expandedPalette = model.expandedPalette == .font ? .none : .font
        } label: {
            HStack(spacing: 4) {
                Text(model.fontFamily.displayName)
                    .font(Font(AnnotationTextLayout.font(size: 12, weight: .medium, family: model.fontFamily) as CTFont))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .padding(.horizontal, 7)
            .frame(width: 104, height: 24, alignment: .leading)
            .background(
                model.expandedPalette == .font ? Color.white.opacity(0.2) : Color.white.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Font")
    }

    private var fontGrid: some View {
        let families = AnnotationFontFamily.allCases
        let columns = 4
        let rows = stride(from: 0, to: families.count, by: columns).map {
            Array(families[$0..<min($0 + columns, families.count)])
        }
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(0..<rows.count, id: \.self) { rowIndex in
                HStack(spacing: 3) {
                    ForEach(rows[rowIndex]) { family in
                        let isSelected = model.fontFamily == family
                        Button {
                            guard model.fontFamily != family else { return }
                            model.fontFamily = family
                            model.onFontFamilyChanged?(family)
                        } label: {
                            Text(family.displayName)
                                .font(Font(AnnotationTextLayout.font(
                                    size: 12.5,
                                    weight: model.fontWeight,
                                    family: family,
                                    italic: model.italic
                                ) as CTFont))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .frame(width: 96, height: 24)
                                .background(
                                    isSelected ? Color.accentColor.opacity(0.88) : Color.white.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.bottom, 1)
    }

    private var italicButton: some View {
        Button {
            model.italic.toggle()
            model.onItalicChanged?(model.italic)
        } label: {
            Text("I")
                .font(.system(size: 13, weight: .semibold, design: .serif).italic())
                .foregroundStyle(model.italic ? Color.white : Color.white.opacity(0.72))
                .frame(width: 22, height: 24)
                .background(
                    model.italic ? Color.accentColor.opacity(0.88) : Color.white.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Italic")
    }

    private var weightPicker: some View {
        HStack(spacing: 1) {
            ForEach(AnnotationFontWeight.allCases) { weight in
                let isSelected = model.fontWeight == weight
                Button {
                    guard model.fontWeight != weight else { return }
                    model.fontWeight = weight
                    model.onFontWeightChanged?(weight)
                } label: {
                    Text("A")
                        .font(.system(size: 13, weight: weight.swiftUIWeight))
                        .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.72))
                        .frame(width: 22, height: 24)
                        .background(
                            isSelected ? Color.accentColor.opacity(0.88) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(weight.displayName)
            }
        }
    }

    private var sizeControl: some View {
        HStack(spacing: 6) {
            Image(systemName: "textformat.size")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))

            FontSizeSlider(
                model: model,
                range: AnnotationTextLayout.minFontSize...AnnotationTextLayout.maxFontSize
            )
            .frame(width: 150, height: 24)
            .help("Drag to scale text")

            HStack(spacing: 1) {
                FontSizeField(model: model)
                    .frame(width: 32, height: 18)
                Text("pt")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .padding(.horizontal, 5)
            .frame(height: 22)
            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .help("Type a font size (\(Int(AnnotationTextLayout.minFontSize))–\(Int(AnnotationTextLayout.maxFontSize)) pt) and press Enter")
        }
    }

    static func format(_ size: Double) -> String {
        size == size.rounded() ? String(Int(size)) : String(format: "%.1f", size)
    }

    private var paletteRow: some View {
        HStack(spacing: 6) {
            if model.expandedPalette == .background {
                Button {
                    model.backgroundColor = nil
                    model.onBackgroundChanged?(nil)
                } label: {
                    Circle()
                        .strokeBorder(Color.white.opacity(model.backgroundColor == nil ? 1 : 0.5), lineWidth: model.backgroundColor == nil ? 2 : 1)
                        .frame(width: 16, height: 16)
                        .overlay(
                            Rectangle()
                                .fill(Color.red.opacity(0.9))
                                .frame(width: 1.4, height: 14)
                                .rotationEffect(.degrees(45))
                        )
                }
                .buttonStyle(.plain)
                .help("No Background")
            }

            ForEach(AnnotationColor.palette, id: \.self) { swatch in
                let current = model.expandedPalette == .textColor ? model.textColor : model.backgroundColor
                let isSelected = current == swatch
                Button {
                    if model.expandedPalette == .textColor {
                        model.textColor = swatch
                        model.onTextColorChanged?(swatch)
                    } else {
                        model.backgroundColor = swatch
                        model.onBackgroundChanged?(swatch)
                    }
                } label: {
                    Circle()
                        .fill(swatch.swiftUIColor)
                        .frame(width: 16, height: 16)
                        .overlay(
                            Circle().strokeBorder(
                                isSelected ? Color.white : Color.white.opacity(0.28),
                                lineWidth: isSelected ? 2 : 0.8
                            )
                        )
                        .scaleEffect(isSelected ? 1.12 : 1.0)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 1)
    }

    // MARK: - Building blocks

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 1, height: 18)
    }

    private func colorButton<Label: View>(
        help: String,
        isOpen: Bool,
        palette: TextStyleBarModel.Palette,
        @ViewBuilder label: () -> Label
    ) -> some View {
        Button {
            model.expandedPalette = isOpen ? .none : palette
        } label: {
            label()
                .frame(width: 26, height: 24)
                .background(
                    isOpen ? Color.white.opacity(0.2) : Color.white.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func barIconButton(symbol: String, help: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(tint ?? Color.white.opacity(0.85))
                .frame(width: 24, height: 24)
                .background(
                    (tint?.opacity(0.16) ?? Color.white.opacity(0.06)),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Logarithmic slider so small sizes stay precise while still reaching large ones.
/// Drags are relative (no jump to the click point), run at reduced sensitivity, and use global
/// coordinates so the bar repositioning can't feed back into the value.
private struct FontSizeSlider: View {
    @ObservedObject var model: TextStyleBarModel
    let range: ClosedRange<Double>

    /// Fraction of the track a pointer movement of one track-width covers.
    private let sensitivity: Double = 0.45

    private func fraction(for value: Double) -> Double {
        let lo = log(range.lowerBound), hi = log(range.upperBound)
        return min(1, max(0, (log(max(range.lowerBound, value)) - lo) / (hi - lo)))
    }

    private func value(for fraction: Double) -> Double {
        let lo = log(range.lowerBound), hi = log(range.upperBound)
        return exp(lo + min(1, max(0, fraction)) * (hi - lo))
    }

    var body: some View {
        GeometryReader { geo in
            let thumbSize: CGFloat = 12
            let trackWidth = max(1, geo.size.width - thumbSize)
            let current = fraction(for: model.fontSize)
            let thumbCenterX = thumbSize / 2 + trackWidth * current

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.18))
                    .frame(height: 4)
                    .padding(.horizontal, thumbSize / 2)
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: max(4, trackWidth * current), height: 4)
                    .padding(.leading, thumbSize / 2)
                Circle()
                    .fill(Color.white)
                    .frame(width: thumbSize, height: thumbSize)
                    .shadow(color: .black.opacity(0.35), radius: 2, x: 0, y: 1)
                    .position(x: thumbCenterX, y: geo.size.height / 2)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { drag in
                        if model.sliderDragStartSize == nil {
                            model.sliderDragStartSize = model.fontSize
                            model.onFontSizeEditingChanged?(true)
                        }
                        let startFraction = fraction(for: model.sliderDragStartSize ?? model.fontSize)
                        let delta = Double(drag.translation.width / trackWidth) * sensitivity
                        model.setFontSize(value(for: startFraction + delta))
                    }
                    .onEnded { _ in
                        model.sliderDragStartSize = nil
                        model.onFontSizeEditingChanged?(false)
                    }
            )
        }
    }
}

/// Small AppKit number field: Enter or clicking away applies the typed size.
private struct FontSizeField: NSViewRepresentable {
    @ObservedObject var model: TextStyleBarModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.alignment = .right
        field.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        field.textColor = .white
        field.delegate = context.coordinator
        field.stringValue = TextStyleBarView.format(model.fontSize)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.model = model
        // Don't clobber what the user is typing.
        if field.currentEditor() == nil {
            field.stringValue = TextStyleBarView.format(model.fontSize)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var model: TextStyleBarModel

        init(model: TextStyleBarModel) { self.model = model }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard let field = control as? NSTextField else { return false }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                // Ending editing applies the value (controlTextDidEndEditing).
                field.window?.makeFirstResponder(nil)
                model.onSizeFieldFinished?()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                field.stringValue = TextStyleBarView.format(model.fontSize)
                field.window?.makeFirstResponder(nil)
                model.onSizeFieldFinished?()
                return true
            }
            return false
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            apply(field)
        }

        private func apply(_ field: NSTextField) {
            let cleaned = field.stringValue
                .replacingOccurrences(of: ",", with: ".")
                .trimmingCharacters(in: .whitespaces)
            if let value = Double(cleaned), value.isFinite {
                model.setFontSize(value)
            }
            field.stringValue = TextStyleBarView.format(model.fontSize)
        }
    }
}

extension AnnotationColor {
    var swiftUIColor: Color {
        Color(red: red, green: green, blue: blue, opacity: alpha)
    }

    var nsColor: NSColor {
        NSColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    var luminance: Double {
        red * 0.299 + green * 0.587 + blue * 0.114
    }
}

extension AnnotationFontWeight {
    var swiftUIWeight: Font.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        }
    }

}
