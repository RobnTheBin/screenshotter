import AppKit
import AVFoundation
import SwiftUI
import ScreenshotterCore

@MainActor
public final class ThumbnailCardModel: ObservableObject, Identifiable {
    public let id: UUID
    public let item: CaptureItem
    @Published public var previewImage: NSImage?
    @Published public var isHovered: Bool = false
    @Published public var isPinned: Bool = false
    @Published public var toastText: String?
    @Published public var remainingFraction: Double = 1.0

    public init(item: CaptureItem, initialImage: NSImage? = nil) {
        self.id = item.id
        self.item = item
        self.previewImage = initialImage
        if initialImage == nil {
            loadPreviewAsync()
        }
    }

    public func flashToast(_ message: String) {
        toastText = message
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.4))
            if self?.toastText == message {
                self?.toastText = nil
            }
        }
    }

    private func loadPreviewAsync() {
        let url = item.fileURL
        let kind = item.kind
        Task.detached(priority: .userInitiated) {
            let loaded: NSImage?
            switch kind {
            case .screenshot, .gif:
                loaded = NSImage(contentsOf: url)
            case .video:
                let asset = AVURLAsset(url: url)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 720, height: 720)
                if let cgImage = try? await generator.image(at: .zero).image {
                    loaded = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                } else {
                    loaded = nil
                }
            }
            await MainActor.run { [weak self] in
                self?.previewImage = loaded
            }
        }
    }
}

public struct ThumbnailCardView: View {
    @ObservedObject var model: ThumbnailCardModel
    let size: ThumbnailSize
    let showTimerBar: Bool
    let onActionButton: (ThumbnailMouseAction) -> Void
    let onDismiss: () -> Void

    private var badgeColor: Color {
        switch model.item.kind {
        case .screenshot: return .blue
        case .gif: return .purple
        case .video: return .red
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Preview area
            ZStack {
                Color(nsColor: NSColor(white: 0.12, alpha: 1.0))

                if let image = model.previewImage {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }

                if model.item.kind == .video {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.white.opacity(0.92))
                        .shadow(color: .black.opacity(0.45), radius: 6, x: 0, y: 2)
                }

                // Top badges & dismiss/pin controls
                VStack {
                    HStack(spacing: 5) {
                        HStack(spacing: 4) {
                            Image(systemName: model.item.kind.symbolName)
                                .font(.system(size: 9.5, weight: .bold))
                            Text(model.item.kind.badgeLabel)
                                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            if let duration = model.item.formattedDuration {
                                Text(duration)
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            }
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(badgeColor.opacity(0.86), in: Capsule())

                        if model.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.yellow)
                                .padding(4)
                                .background(Color.black.opacity(0.55), in: Circle())
                        }

                        Spacer()

                        if model.isHovered {
                            Button {
                                onDismiss()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 20, height: 20)
                                    .background(Color.black.opacity(0.65), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .help("Dismiss (or drag right)")
                        }
                    }
                    .padding(8)

                    Spacer()

                    if let toast = model.toastText {
                        Text(toast)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.78), in: Capsule())
                            .padding(.bottom, 8)
                            .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    }
                }
            }
            .frame(height: size.previewHeight)
            .clipped()

            // Footer metadata & quick action buttons
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.item.fileURL.lastPathComponent)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(model.item.dimensionsText) • \(model.item.formattedFileSize)")
                        .font(.system(size: 9.5, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                HStack(spacing: 3) {
                    FooterMiniButton(symbol: "doc.on.doc", help: "Copy to Clipboard") {
                        onActionButton(.copyToClipboard)
                    }
                    FooterMiniButton(symbol: "folder", help: "Reveal in Finder") {
                        onActionButton(.revealInFinder)
                    }
                    FooterMiniButton(
                        symbol: model.isPinned ? "pin.slash.fill" : "pin",
                        help: model.isPinned ? "Unpin" : "Pin"
                    ) {
                        onActionButton(.togglePin)
                    }
                    FooterMiniButton(symbol: "trash", help: "Move to Trash") {
                        onActionButton(.moveToTrash)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(.regularMaterial)

            // Subtle auto-hide countdown bar
            if showTimerBar && !model.isPinned {
                GeometryReader { geo in
                    Rectangle()
                        .fill(Color.accentColor.opacity(0.82))
                        .frame(width: max(0, geo.size.width * model.remainingFraction))
                }
                .frame(height: 2.5)
                .background(Color.primary.opacity(0.08))
            }
        }
        .frame(width: size.cardWidth)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.20), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.32), radius: 14, x: 0, y: 6)
        .padding(8) // Breathing room for drop shadow inside borderless panel
        .animation(.easeInOut(duration: 0.16), value: model.isHovered)
        .animation(.easeInOut(duration: 0.16), value: model.toastText)
    }
}

private struct FooterMiniButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
