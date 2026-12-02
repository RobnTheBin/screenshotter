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

    public var bitsPerPixelFactor: Double {
        switch self {
        case .compact: return 0.08
        case .balanced: return 0.16
        case .high: return 0.30
        }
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
    public var videoFPS: Int
    public var videoQuality: VideoQuality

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
        gifFPS: 15,
        gifMaxWidth: 1280,
        videoFPS: 60,
        videoQuality: .balanced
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
