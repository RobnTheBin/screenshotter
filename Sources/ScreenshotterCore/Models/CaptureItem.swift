import Foundation
import CoreGraphics

public enum CaptureKind: String, Codable, Sendable, CaseIterable {
    case screenshot
    case gif
    case video

    public var badgeLabel: String {
        switch self {
        case .screenshot: return "PNG"
        case .gif: return "GIF"
        case .video: return "MP4"
        }
    }

    public var fileExtension: String {
        switch self {
        case .screenshot: return "png"
        case .gif: return "gif"
        case .video: return "mp4"
        }
    }

    public var filenamePrefix: String {
        switch self {
        case .screenshot: return "Screenshot"
        case .gif: return "Recording"
        case .video: return "Video"
        }
    }

    public var symbolName: String {
        switch self {
        case .screenshot: return "camera.viewfinder"
        case .gif: return "photo.stack"
        case .video: return "video.fill"
        }
    }
}

public struct CaptureItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let fileURL: URL
    public let kind: CaptureKind
    public let createdAt: Date
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let durationSeconds: Double?
    public let fileSizeBytes: Int64

    public init(
        id: UUID = UUID(),
        fileURL: URL,
        kind: CaptureKind,
        createdAt: Date = Date(),
        pixelWidth: Int,
        pixelHeight: Int,
        durationSeconds: Double? = nil,
        fileSizeBytes: Int64 = 0
    ) {
        self.id = id
        self.fileURL = fileURL
        self.kind = kind
        self.createdAt = createdAt
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.durationSeconds = durationSeconds
        self.fileSizeBytes = fileSizeBytes
    }

    public var dimensionsText: String {
        "\(pixelWidth) × \(pixelHeight)"
    }

    public var formattedDuration: String? {
        guard let durationSeconds else { return nil }
        let total = max(0, Int(durationSeconds.rounded()))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }

    public var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }

    public var displayBadgeLabel: String {
        if kind == .gif && fileURL.pathExtension.lowercased() == "heics" {
            return "HEIC"
        }
        return kind.badgeLabel
    }
}
