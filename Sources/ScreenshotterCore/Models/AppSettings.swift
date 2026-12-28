import Foundation

public enum ThumbnailCorner: String, CaseIterable, Identifiable, Codable, Sendable {
    case bottomRight
    case bottomLeft
    case topRight
    case topLeft

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bottomRight: return "Bottom Right"
        case .bottomLeft: return "Bottom Left"
        case .topRight: return "Top Right"
        case .topLeft: return "Top Left"
        }
    }

    public var isBottom: Bool {
        self == .bottomRight || self == .bottomLeft
    }

    public var isRight: Bool {
        self == .bottomRight || self == .topRight
    }
}

public enum ThumbnailSize: String, CaseIterable, Identifiable, Codable, Sendable {
    case small
    case medium
    case large

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }

    public var cardWidth: Double {
        switch self {
        case .small: return 220
        case .medium: return 280
        case .large: return 348
        }
    }

    public var previewHeight: Double {
        switch self {
        case .small: return 126
        case .medium: return 162
        case .large: return 204
        }
    }
}

public enum ThumbnailHideCondition: String, CaseIterable, Identifiable, Codable, Sendable {
    case afterDuration
    case manualOnly
    case onAppSwitch
    case afterDurationOrAppSwitch

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .afterDuration: return "After timeout"
        case .manualOnly: return "Manual dismiss only"
        case .onAppSwitch: return "When switching apps"
        case .afterDurationOrAppSwitch: return "After timeout or app switch"
        }
    }

    public var usesTimer: Bool {
        self == .afterDuration || self == .afterDurationOrAppSwitch
    }

    public var hidesOnAppSwitch: Bool {
        self == .onAppSwitch || self == .afterDurationOrAppSwitch
    }
}

public enum ThumbnailMouseAction: String, CaseIterable, Identifiable, Codable, Sendable {
    case revealInFinder
    case openFile
    case copyToClipboard
    case copyFilePath
    case quickLook
    case togglePin
    case dismiss
    case moveToTrash
    case none

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .revealInFinder: return "Open Destination (Reveal in Finder)"
        case .openFile: return "Open File"
        case .copyToClipboard: return "Copy to Clipboard"
        case .copyFilePath: return "Copy File Path"
        case .quickLook: return "Quick Look Preview"
        case .togglePin: return "Pin / Keep Visible"
        case .dismiss: return "Dismiss Thumbnail"
        case .moveToTrash: return "Move to Trash & Dismiss"
        case .none: return "Do Nothing"
        }
    }

    public var symbolName: String {
        switch self {
        case .revealInFinder: return "folder"
        case .openFile: return "arrow.up.forward.square"
        case .copyToClipboard: return "doc.on.doc"
        case .copyFilePath: return "link"
        case .quickLook: return "eye"
        case .togglePin: return "pin"
        case .dismiss: return "xmark.circle"
        case .moveToTrash: return "trash"
        case .none: return "nosign"
        }
    }
}

public enum MonthFolderFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case yearDashMonth = "yyyy-MM"
    case yearSlashMonth = "yyyy/MM"
    case yearMonthName = "yyyy-MM (MMMM)"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .yearDashMonth: return "2026-12"
        case .yearSlashMonth: return "2026/12"
        case .yearMonthName: return "2026-12 (December)"
        }
    }
}

public enum AnimatedFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case gif
    case heics

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .gif: return "GIF (.gif — Universal)"
        case .heics: return "Animated HEIC (.heics — Smallest, Apple Devices)"
        }
    }

    public var fileExtension: String {
        switch self {
        case .gif: return "gif"
        case .heics: return "heics"
        }
    }
}

public enum VideoScale: String, CaseIterable, Identifiable, Codable, Sendable {
    case standard1x
    case balanced15x
    case nativeRetina

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .standard1x: return "1× (Smallest)"
        case .balanced15x: return "1.5× (Balanced)"
        case .nativeRetina: return "Native Retina"
        }
    }

    public var maxScaleFactor: Double {
        switch self {
        case .standard1x: return 1.0
        case .balanced15x: return 1.5
        case .nativeRetina: return 4.0
        }
    }
}

public enum VideoCodec: String, CaseIterable, Identifiable, Codable, Sendable {
    case hevc
    case h264

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .hevc: return "HEVC / H.265 (Smallest)"
        case .h264: return "H.264 (Most Compatible)"
        }
    }
}

public enum GifQuality: String, CaseIterable, Identifiable, Codable, Sendable {
    case compact
    case balanced
    case high

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .compact: return "Compact"
        case .balanced: return "Balanced"
        case .high: return "High"
        }
    }

    public var maxColors: Int {
        switch self {
        case .compact: return 63
        case .balanced: return 127
        case .high: return 255
        }
    }

    public var temporalToleranceSq: Int {
        switch self {
        case .compact: return 900
        case .balanced: return 450
        case .high: return 120
        }
    }

    public var spatialSnapSq: Int {
        switch self {
        case .compact: return 650
        case .balanced: return 300
        case .high: return 0
        }
    }

    public var lossyLZWDistSq: Int {
        switch self {
        case .compact: return 1400
        case .balanced: return 750
        case .high: return 150
        }
    }

    public var allowsScrollThinning: Bool {
        switch self {
        case .compact: return true
        case .balanced: return true
        case .high: return false
        }
    }

    public var heicCompressionQuality: Double {
        switch self {
        case .compact: return 0.50
        case .balanced: return 0.65
        case .high: return 0.80
        }
    }
}

public enum VideoQuality: String, CaseIterable, Identifiable, Codable, Sendable {
    case compact
    case balanced
    case high

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .compact: return "Compact"
        case .balanced: return "Balanced"
        case .high: return "High"
        }
    }

    public var hevcQuality: Double {
        switch self {
        case .compact: return 0.44
        case .balanced: return 0.56
        case .high: return 0.70
        }
    }

    public var maxDimension: Int {
        switch self {
        case .compact: return 1920
        case .balanced: return 2560
        case .high: return 4096
        }
    }

    public var bitsPerPixelFactor: Double {
        switch self {
        case .compact: return 0.020
        case .balanced: return 0.040
        case .high: return 0.080
        }
    }

    public var h264MinBitrate: Int {
        switch self {
        case .compact: return 350_000
        case .balanced: return 500_000
        case .high: return 800_000
        }
    }

    public var h264MaxBitrate: Int {
        switch self {
        case .compact: return 2_500_000
        case .balanced: return 5_500_000
        case .high: return 12_000_000
        }
    }

    public func h264TargetBitrate(width: Int, height: Int, fps: Int) -> Int {
        let clampedFPS = Double(max(1, fps))
        let effectiveFPS = min(clampedFPS, 30.0) + max(0.0, clampedFPS - 30.0) * 0.45
        let raw = Int(Double(max(1, width) * max(1, height)) * effectiveFPS * bitsPerPixelFactor)
        return min(h264MaxBitrate, max(h264MinBitrate, raw))
    }
}

public struct AppSettingsData: Codable, Equatable, Sendable {
    public var saveFolderPath: String
    public var monthFolderFormat: MonthFolderFormat
    public var copyToClipboard: Bool
    public var playCaptureSound: Bool
    public var showCursorInRecordings: Bool

    public var fullscreenShortcut: HotkeyCombo
    public var areaShortcut: HotkeyCombo
    public var recordingShortcut: HotkeyCombo
    public var commentaryShortcut: HotkeyCombo

    public var showThumbnailOverlay: Bool
    public var thumbnailCorner: ThumbnailCorner
    public var thumbnailSize: ThumbnailSize
    public var thumbnailHideCondition: ThumbnailHideCondition
    public var thumbnailDurationSeconds: Double
    public var dismissThumbnailAfterAction: Bool
    public var maxStackedThumbnails: Int

    public var thumbnailLeftClickAction: ThumbnailMouseAction
    public var thumbnailMiddleClickAction: ThumbnailMouseAction
    public var thumbnailRightClickAction: ThumbnailMouseAction

    public var gifFPS: Int
    public var gifMaxWidth: Int
    public var gifQuality: GifQuality
    public var animatedFormat: AnimatedFormat
    public var videoFPS: Int
    public var videoQuality: VideoQuality
    public var videoCodec: VideoCodec
    public var videoScale: VideoScale

    public init(
        saveFolderPath: String,
        monthFolderFormat: MonthFolderFormat,
        copyToClipboard: Bool,
        playCaptureSound: Bool,
        showCursorInRecordings: Bool,
        fullscreenShortcut: HotkeyCombo,
        areaShortcut: HotkeyCombo,
        recordingShortcut: HotkeyCombo = .defaultRecording,
        commentaryShortcut: HotkeyCombo = .defaultCommentary,
        showThumbnailOverlay: Bool,
        thumbnailCorner: ThumbnailCorner,
        thumbnailSize: ThumbnailSize,
        thumbnailHideCondition: ThumbnailHideCondition,
        thumbnailDurationSeconds: Double,
        dismissThumbnailAfterAction: Bool,
        maxStackedThumbnails: Int,
        thumbnailLeftClickAction: ThumbnailMouseAction,
        thumbnailMiddleClickAction: ThumbnailMouseAction,
        thumbnailRightClickAction: ThumbnailMouseAction,
        gifFPS: Int,
        gifMaxWidth: Int,
        gifQuality: GifQuality = .balanced,
        animatedFormat: AnimatedFormat = .gif,
        videoFPS: Int,
        videoQuality: VideoQuality,
        videoCodec: VideoCodec = .hevc,
        videoScale: VideoScale = .balanced15x
    ) {
        self.saveFolderPath = saveFolderPath
        self.monthFolderFormat = monthFolderFormat
        self.copyToClipboard = copyToClipboard
        self.playCaptureSound = playCaptureSound
        self.showCursorInRecordings = showCursorInRecordings
        self.fullscreenShortcut = fullscreenShortcut
        self.areaShortcut = areaShortcut
        self.recordingShortcut = recordingShortcut
        self.commentaryShortcut = commentaryShortcut
        self.showThumbnailOverlay = showThumbnailOverlay
        self.thumbnailCorner = thumbnailCorner
        self.thumbnailSize = thumbnailSize
        self.thumbnailHideCondition = thumbnailHideCondition
        self.thumbnailDurationSeconds = thumbnailDurationSeconds
        self.dismissThumbnailAfterAction = dismissThumbnailAfterAction
        self.maxStackedThumbnails = maxStackedThumbnails
        self.thumbnailLeftClickAction = thumbnailLeftClickAction
        self.thumbnailMiddleClickAction = thumbnailMiddleClickAction
        self.thumbnailRightClickAction = thumbnailRightClickAction
        self.gifFPS = gifFPS
        self.gifMaxWidth = gifMaxWidth
        self.gifQuality = gifQuality
        self.animatedFormat = animatedFormat
        self.videoFPS = videoFPS
        self.videoQuality = videoQuality
        self.videoCodec = videoCodec
        self.videoScale = videoScale
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self.default
        self.saveFolderPath = try container.decodeIfPresent(String.self, forKey: .saveFolderPath) ?? defaults.saveFolderPath
        self.monthFolderFormat = try container.decodeIfPresent(MonthFolderFormat.self, forKey: .monthFolderFormat) ?? defaults.monthFolderFormat
        self.copyToClipboard = try container.decodeIfPresent(Bool.self, forKey: .copyToClipboard) ?? defaults.copyToClipboard
        self.playCaptureSound = try container.decodeIfPresent(Bool.self, forKey: .playCaptureSound) ?? defaults.playCaptureSound
        self.showCursorInRecordings = try container.decodeIfPresent(Bool.self, forKey: .showCursorInRecordings) ?? defaults.showCursorInRecordings
        self.fullscreenShortcut = try container.decodeIfPresent(HotkeyCombo.self, forKey: .fullscreenShortcut) ?? defaults.fullscreenShortcut
        self.areaShortcut = try container.decodeIfPresent(HotkeyCombo.self, forKey: .areaShortcut) ?? defaults.areaShortcut
        self.recordingShortcut = try container.decodeIfPresent(HotkeyCombo.self, forKey: .recordingShortcut) ?? defaults.recordingShortcut
        self.commentaryShortcut = try container.decodeIfPresent(HotkeyCombo.self, forKey: .commentaryShortcut) ?? defaults.commentaryShortcut
        self.showThumbnailOverlay = try container.decodeIfPresent(Bool.self, forKey: .showThumbnailOverlay) ?? defaults.showThumbnailOverlay
        self.thumbnailCorner = try container.decodeIfPresent(ThumbnailCorner.self, forKey: .thumbnailCorner) ?? defaults.thumbnailCorner
        self.thumbnailSize = try container.decodeIfPresent(ThumbnailSize.self, forKey: .thumbnailSize) ?? defaults.thumbnailSize
        self.thumbnailHideCondition = try container.decodeIfPresent(ThumbnailHideCondition.self, forKey: .thumbnailHideCondition) ?? defaults.thumbnailHideCondition
        self.thumbnailDurationSeconds = try container.decodeIfPresent(Double.self, forKey: .thumbnailDurationSeconds) ?? defaults.thumbnailDurationSeconds
        self.dismissThumbnailAfterAction = try container.decodeIfPresent(Bool.self, forKey: .dismissThumbnailAfterAction) ?? defaults.dismissThumbnailAfterAction
        self.maxStackedThumbnails = try container.decodeIfPresent(Int.self, forKey: .maxStackedThumbnails) ?? defaults.maxStackedThumbnails
        self.thumbnailLeftClickAction = try container.decodeIfPresent(ThumbnailMouseAction.self, forKey: .thumbnailLeftClickAction) ?? defaults.thumbnailLeftClickAction
        self.thumbnailMiddleClickAction = try container.decodeIfPresent(ThumbnailMouseAction.self, forKey: .thumbnailMiddleClickAction) ?? defaults.thumbnailMiddleClickAction
        self.thumbnailRightClickAction = try container.decodeIfPresent(ThumbnailMouseAction.self, forKey: .thumbnailRightClickAction) ?? defaults.thumbnailRightClickAction
        self.gifFPS = try container.decodeIfPresent(Int.self, forKey: .gifFPS) ?? defaults.gifFPS
        self.gifMaxWidth = try container.decodeIfPresent(Int.self, forKey: .gifMaxWidth) ?? defaults.gifMaxWidth
        self.gifQuality = try container.decodeIfPresent(GifQuality.self, forKey: .gifQuality) ?? defaults.gifQuality
        self.animatedFormat = try container.decodeIfPresent(AnimatedFormat.self, forKey: .animatedFormat) ?? defaults.animatedFormat
        self.videoFPS = try container.decodeIfPresent(Int.self, forKey: .videoFPS) ?? defaults.videoFPS
        self.videoQuality = try container.decodeIfPresent(VideoQuality.self, forKey: .videoQuality) ?? defaults.videoQuality
        self.videoCodec = try container.decodeIfPresent(VideoCodec.self, forKey: .videoCodec) ?? defaults.videoCodec
        self.videoScale = try container.decodeIfPresent(VideoScale.self, forKey: .videoScale) ?? defaults.videoScale
    }

    public static func defaultSaveFolderPath() -> String {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Pictures")
        return pictures.appendingPathComponent("Screenshotter", isDirectory: true).path
    }

    public static let `default` = AppSettingsData(
        saveFolderPath: defaultSaveFolderPath(),
        monthFolderFormat: .yearDashMonth,
        copyToClipboard: true,
        playCaptureSound: true,
        showCursorInRecordings: true,
        fullscreenShortcut: .defaultFullscreen,
        areaShortcut: .defaultArea,
        showThumbnailOverlay: true,
        thumbnailCorner: .bottomRight,
        thumbnailSize: .medium,
        thumbnailHideCondition: .afterDuration,
        thumbnailDurationSeconds: 8.0,
        dismissThumbnailAfterAction: false,
        maxStackedThumbnails: 5,
        thumbnailLeftClickAction: .revealInFinder,
        thumbnailMiddleClickAction: .openFile,
        thumbnailRightClickAction: .copyToClipboard,
        gifFPS: 12,
        gifMaxWidth: 960,
        gifQuality: .balanced,
        animatedFormat: .gif,
        videoFPS: 30,
        videoQuality: .balanced,
        videoCodec: .hevc,
        videoScale: .balanced15x
    )
}

@MainActor
public final class SettingsStore: ObservableObject {
    private static let storageKey = "com.screenshotter.settings.v1"
    private let defaults: UserDefaults

    @Published public var data: AppSettingsData {
        didSet {
            save()
            onSettingsChanged?(data)
        }
    }

    public var onSettingsChanged: ((AppSettingsData) -> Void)?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let raw = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(AppSettingsData.self, from: raw) {
            self.data = decoded
        } else {
            self.data = .default
        }
    }

    public var saveFolderURL: URL {
        URL(fileURLWithPath: (data.saveFolderPath as NSString).expandingTildeInPath, isDirectory: true)
    }

    public func save() {
        if let encoded = try? JSONEncoder().encode(data) {
            defaults.set(encoded, forKey: Self.storageKey)
        }
    }

    public func resetToDefaults() {
        data = .default
    }
}
