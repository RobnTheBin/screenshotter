import AppKit
import SwiftUI
import ScreenshotterCore

@MainActor
private final class SettingsNavigationModel: ObservableObject {
    @Published var selectedTab: SettingsTab = .general
}

private enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General"
    case shortcuts = "Shortcuts"
    case thumbnails = "Thumbnails"
    case recording = "Recording"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .shortcuts: return "command"
        case .thumbnails: return "rectangle.stack"
        case .recording: return "record.circle"
        }
    }
}

public struct SettingsView: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var updater: AppUpdater
    let hasScreenPermission: () -> Bool
    let onRequestPermission: () -> Void
    let onOpenSaveFolder: () -> Void

    @StateObject private var nav = SettingsNavigationModel()

    public init(
        settingsStore: SettingsStore,
        updater: AppUpdater,
        hasScreenPermission: @escaping () -> Bool,
        onRequestPermission: @escaping () -> Void,
        onOpenSaveFolder: @escaping () -> Void
    ) {
        self.settingsStore = settingsStore
        self.updater = updater
        self.hasScreenPermission = hasScreenPermission
        self.onRequestPermission = onRequestPermission
        self.onOpenSaveFolder = onOpenSaveFolder
    }

    public var body: some View {
        TabView(selection: $nav.selectedTab) {
            generalTab
                .tabItem {
                    Label(SettingsTab.general.rawValue, systemImage: SettingsTab.general.symbol)
                }
                .tag(SettingsTab.general)

            shortcutsTab
                .tabItem {
                    Label(SettingsTab.shortcuts.rawValue, systemImage: SettingsTab.shortcuts.symbol)
                }
                .tag(SettingsTab.shortcuts)

            thumbnailsTab
                .tabItem {
                    Label(SettingsTab.thumbnails.rawValue, systemImage: SettingsTab.thumbnails.symbol)
                }
                .tag(SettingsTab.thumbnails)

            recordingTab
                .tabItem {
                    Label(SettingsTab.recording.rawValue, systemImage: SettingsTab.recording.symbol)
                }
                .tag(SettingsTab.recording)
        }
        .frame(width: 560, height: 500)
    }

    // MARK: - General Tab

    private var generalTab: some View {
        Form {
            Section("Storage & Monthly Organization") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(settingsStore.data.saveFolderPath)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))

                        Button("Choose…") {
                            chooseSaveFolder()
                        }

                        Button {
                            onOpenSaveFolder()
                        } label: {
                            Image(systemName: "folder")
                        }
                        .help("Open Folder in Finder")
                    }

                    Picker("Monthly Subfolder Format", selection: $settingsStore.data.monthFolderFormat) {
                        ForEach(MonthFolderFormat.allCases) { format in
                            Text(format.displayName).tag(format)
                        }
                    }

                    let exampleFolder = CaptureStorageManager().monthFolderURL(
                        baseFolder: settingsStore.saveFolderURL,
                        date: Date(),
                        format: settingsStore.data.monthFolderFormat
                    )
                    Text("Example: \(exampleFolder.path)/Screenshot_2026-12-02_13-30-00.png")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Section("Capture Behavior") {
                Toggle("Automatically copy screenshots and recordings to clipboard", isOn: $settingsStore.data.copyToClipboard)
                Toggle("Play shutter sound when capturing", isOn: $settingsStore.data.playCaptureSound)
            }

            Section("Permissions") {
                HStack {
                    let granted = hasScreenPermission()
                    Label(
                        granted ? "Screen Recording access granted" : "Screen Recording access required",
                        systemImage: granted ? "checkmark.shield.fill" : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(granted ? Color.green : Color.orange)

                    Spacer()

                    if !granted {
                        Button("Open System Settings") {
                            onRequestPermission()
                        }
                    }
                }
            }

            Section("Updates") {
                if updater.isEnabled {
                    Toggle("Automatically check for updates", isOn: $updater.checksAutomatically)
                }
                HStack {
                    Text("Version \(updater.currentVersion)")
                        .foregroundStyle(.secondary)
                    Spacer()
                    if updater.isEnabled {
                        Button("Check for Updates…") {
                            updater.checkForUpdates()
                        }
                    } else {
                        Text("Updates are off in development builds")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                HStack {
                    Spacer()
                    Button("Reset All Preferences to Defaults", role: .destructive) {
                        settingsStore.resetToDefaults()
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Shortcuts Tab

    private var shortcutsTab: some View {
        Form {
            Section("Global Capture Shortcuts") {
                ShortcutRecorderView(
                    title: "Capture Full Screen",
                    shortcut: $settingsStore.data.fullscreenShortcut,
                    defaultShortcut: .defaultFullscreen
                )
                ShortcutRecorderView(
                    title: "Area Screenshot / GIF / Video",
                    shortcut: $settingsStore.data.areaShortcut,
                    defaultShortcut: .defaultArea
                )
                ShortcutRecorderView(
                    title: "Record Full Screen / Finish Recording",
                    shortcut: $settingsStore.data.recordingShortcut,
                    defaultShortcut: .defaultRecording
                )
                ShortcutRecorderView(
                    title: "Record Full Screen with Commentary",
                    shortcut: $settingsStore.data.commentaryShortcut,
                    defaultShortcut: .defaultCommentary
                )
                Text("With an area drawn in the area tool, the recording shortcut records just that area.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text("Click any shortcut pill and press a key combination with at least one modifier key.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section("Area Overlay Shortcuts") {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    shortcutRow("A", "Arrow tool")
                    shortcutRow("F", "Freehand drawing")
                    shortcutRow("R", "Rectangle")
                    shortcutRow("C", "Circle / Ellipse")
                    shortcutRow("T", "Text annotation")
                    shortcutRow("L", "Straight line")
                    shortcutRow("H", "Highlighter")
                    shortcutRow("B", "Pixelate / Blur")
                    shortcutRow("N", "Step counter (1, 2, 3…)")
                    shortcutRow("S", "Adjust / move area")
                    shortcutRow("G", "Start / Pause GIF recording")
                    shortcutRow("V", "Start / Pause Video recording")
                    shortcutRow("↵ / Right-Click", "Confirm capture / finish")
                    shortcutRow("Esc", "Cancel overlay")
                }
                .padding(.vertical, 4)
            }
        }
        .formStyle(.grouped)
    }

    private func shortcutRow(_ key: String, _ label: String) -> some View {
        HStack(spacing: 8) {
            Text(key)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Spacer()
        }
    }

    // MARK: - Thumbnails Tab

    private var thumbnailsTab: some View {
        Form {
            Section("Overlay Display") {
                Toggle("Show floating thumbnail preview after capture", isOn: $settingsStore.data.showThumbnailOverlay)

                Group {
                    Picker("Screen Corner", selection: $settingsStore.data.thumbnailCorner) {
                        ForEach(ThumbnailCorner.allCases) { corner in
                            Text(corner.displayName).tag(corner)
                        }
                    }

                    Picker("Thumbnail Size", selection: $settingsStore.data.thumbnailSize) {
                        ForEach(ThumbnailSize.allCases) { size in
                            Text(size.displayName).tag(size)
                        }
                    }
                    .pickerStyle(.segmented)

                    Stepper(
                        "Max Stacked Thumbnails: \(settingsStore.data.maxStackedThumbnails)",
                        value: $settingsStore.data.maxStackedThumbnails,
                        in: 1...10
                    )
                }
                .disabled(!settingsStore.data.showThumbnailOverlay)
            }

            Section("Auto-Hide & Visibility") {
                Picker("Hide Condition", selection: $settingsStore.data.thumbnailHideCondition) {
                    ForEach(ThumbnailHideCondition.allCases) { cond in
                        Text(cond.displayName).tag(cond)
                    }
                }

                if settingsStore.data.thumbnailHideCondition.usesTimer {
                    HStack {
                        Text("Visible Duration")
                        Slider(value: $settingsStore.data.thumbnailDurationSeconds, in: 2...60, step: 1)
                        Text("\(Int(settingsStore.data.thumbnailDurationSeconds))s")
                            .font(.system(size: 12, design: .monospaced))
                            .frame(width: 34, alignment: .trailing)
                    }
                }

                Toggle("Dismiss thumbnail after performing click action", isOn: $settingsStore.data.dismissThumbnailAfterAction)
            }
            .disabled(!settingsStore.data.showThumbnailOverlay)

            Section("Mouse Interactions") {
                Picker("Left Click", selection: $settingsStore.data.thumbnailLeftClickAction) {
                    ForEach(ThumbnailMouseAction.allCases) { action in
                        Text(action.displayName).tag(action)
                    }
                }
                Picker("Middle Click", selection: $settingsStore.data.thumbnailMiddleClickAction) {
                    ForEach(ThumbnailMouseAction.allCases) { action in
                        Text(action.displayName).tag(action)
                    }
                }
                Picker("Right Click", selection: $settingsStore.data.thumbnailRightClickAction) {
                    ForEach(ThumbnailMouseAction.allCases) { action in
                        Text(action.displayName).tag(action)
                    }
                }
                Text("Tip: Click-drag or two-finger swipe any thumbnail to the right to dismiss it immediately. Hovering pauses the auto-hide countdown.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .disabled(!settingsStore.data.showThumbnailOverlay)
        }
        .formStyle(.grouped)
    }

    // MARK: - Recording Tab

    private var recordingTab: some View {
        Form {
            Section("GIF Recording (Press G in Area Tool)") {
                Picker("GIF Frame Rate", selection: $settingsStore.data.gifFPS) {
                    Text("10 FPS (Smallest)").tag(10)
                    Text("12 FPS (Recommended)").tag(12)
                    Text("15 FPS (Balanced)").tag(15)
                    Text("20 FPS (Smooth)").tag(20)
                    Text("24 FPS (Fluid)").tag(24)
                }

                Picker("GIF Max Width", selection: $settingsStore.data.gifMaxWidth) {
                    Text("720 px").tag(720)
                    Text("960 px (Recommended)").tag(960)
                    Text("1280 px").tag(1280)
                    Text("Native Resolution").tag(0)
                }

                Picker("GIF Compression", selection: $settingsStore.data.gifQuality) {
                    ForEach(GifQuality.allCases) { quality in
                        Text(quality.displayName).tag(quality)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Animated Format", selection: $settingsStore.data.animatedFormat) {
                    ForEach(AnimatedFormat.allCases) { format in
                        Text(format.displayName).tag(format)
                    }
                }
            }

            Section("Video Recording (Press V in Area Tool)") {
                Picker("Video Frame Rate", selection: $settingsStore.data.videoFPS) {
                    Text("30 FPS").tag(30)
                    Text("60 FPS").tag(60)
                }
                .pickerStyle(.segmented)

                Picker("Video Quality", selection: $settingsStore.data.videoQuality) {
                    ForEach(VideoQuality.allCases) { quality in
                        Text(quality.displayName).tag(quality)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Resolution Scale", selection: $settingsStore.data.videoScale) {
                    ForEach(VideoScale.allCases) { videoScale in
                        Text(videoScale.displayName).tag(videoScale)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Video Codec", selection: $settingsStore.data.videoCodec) {
                    ForEach(VideoCodec.allCases) { codec in
                        Text(codec.displayName).tag(codec)
                    }
                }
            }

            Section("General Recording") {
                Toggle("Show mouse cursor in GIFs and videos", isOn: $settingsStore.data.showCursorInRecordings)
                Text("While recording, hover over the glass control box to use G/V/Space/P (Pause/Resume), Enter or Right-Click (Finish), and Esc (Cancel) without affecting other apps.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Helpers

    private func chooseSaveFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Select Capture Folder"
        panel.directoryURL = settingsStore.saveFolderURL

        if panel.runModal() == .OK, let selectedURL = panel.url {
            settingsStore.data.saveFolderPath = selectedURL.path
        }
    }
}
