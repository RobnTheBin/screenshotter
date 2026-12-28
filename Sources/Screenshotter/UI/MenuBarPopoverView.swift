import AppKit
import SwiftUI
import ScreenshotterCore

public struct MenuBarPopoverView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var updater: AppUpdater

    public init(coordinator: AppCoordinator, settingsStore: SettingsStore, updater: AppUpdater) {
        self.coordinator = coordinator
        self.settingsStore = settingsStore
        self.updater = updater
    }

    public var body: some View {
        VStack(spacing: 12) {
            // Header
            HStack {
                HStack(spacing: 7) {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text("Screenshotter")
                        .font(.system(size: 13.5, weight: .semibold))
                }
                Spacer()

                Button {
                    coordinator.openSettings()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13))
                        .frame(width: 26, height: 26)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("Settings (⌘,)")

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 12.5))
                        .frame(width: 26, height: 26)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("Quit Screenshotter")
            }

            if !coordinator.hasScreenPermission {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Screen Recording Permission Needed")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("Grant access in System Settings to capture.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Grant") {
                        coordinator.requestScreenPermissionAndOpenSettings()
                    }
                    .controlSize(.small)
                }
                .padding(10)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if let version = updater.availableVersion {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(Color.accentColor)
                    Text("Version \(version) is available")
                        .font(.system(size: 11.5, weight: .semibold))
                    Spacer()
                    Button("Update…") {
                        coordinator.checkForUpdates()
                    }
                    .controlSize(.small)
                }
                .padding(10)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if coordinator.activeBackgroundExports > 0 {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Processing \(coordinator.activeBackgroundExports == 1 ? "recording" : "\(coordinator.activeBackgroundExports) recordings") in background…")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            // Primary capture action tiles
            HStack(spacing: 8) {
                CaptureActionTile(
                    title: "Full Screen",
                    subtitle: settingsStore.data.fullscreenShortcut.displayString,
                    symbol: "macwindow",
                    tint: .blue
                ) {
                    coordinator.triggerFullScreenCapture()
                }

                CaptureActionTile(
                    title: "Area / Record",
                    subtitle: settingsStore.data.areaShortcut.displayString,
                    symbol: "viewfinder",
                    tint: .purple
                ) {
                    coordinator.triggerAreaCapture()
                }
            }

            CaptureActionTile(
                title: coordinator.isRecording ? "Finish Recording" : "Record Full Screen",
                subtitle: settingsStore.data.recordingShortcut.displayString,
                symbol: coordinator.isRecording ? "stop.circle.fill" : "record.circle",
                tint: .red
            ) {
                coordinator.toggleScreenRecording()
            }

            if !coordinator.isRecording {
                CaptureActionTile(
                    title: "Record Full Screen with Commentary",
                    subtitle: settingsStore.data.commentaryShortcut.displayString,
                    symbol: "mic.circle",
                    tint: .red
                ) {
                    coordinator.toggleCommentaryRecording()
                }
                .help("Records your microphone and the sound playing on this Mac")
            }

            // Inline shortcut guide
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text("In Area mode: A/F/R/C/T annotate • G GIF • V Video")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))

            // Recent captures
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Recent Captures")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !coordinator.recentCaptures.isEmpty {
                        Button("Clear List") {
                            coordinator.clearRecentList()
                        }
                        .font(.system(size: 10.5))
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                }

                if coordinator.recentCaptures.isEmpty {
                    HStack {
                        Spacer()
                        VStack(spacing: 4) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 20))
                                .foregroundStyle(.tertiary)
                            Text("No captures yet this session")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 18)
                        Spacer()
                    }
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 9))
                } else {
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(coordinator.recentCaptures.prefix(8)) { item in
                                RecentCaptureRow(
                                    item: item,
                                    onReveal: { coordinator.revealInFinder(item) },
                                    onCopy: { coordinator.copyToClipboard(item) },
                                    onOpen: { coordinator.openCapture(item) }
                                )
                            }
                        }
                    }
                    .frame(maxHeight: 200)
                }
            }

            Divider()

            // Footer folder bar
            HStack {
                Button {
                    coordinator.openSaveFolder()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "folder.fill")
                            .foregroundStyle(Color.accentColor)
                        Text("Open Captures Folder")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                let monthName = CaptureStorageManager().monthFolderURL(
                    baseFolder: settingsStore.saveFolderURL,
                    date: Date(),
                    format: settingsStore.data.monthFolderFormat
                ).lastPathComponent
                Text(monthName)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
        }
        .padding(14)
        .frame(width: 316)
    }
}

@MainActor
private final class HoverStateModel: ObservableObject {
    @Published var hovered = false
}

private struct CaptureActionTile: View {
    let title: String
    let subtitle: String
    let symbol: String
    let tint: Color
    let action: () -> Void

    @StateObject private var hoverState = HoverStateModel()

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: symbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(tint)
                    Spacer()
                    Text(subtitle)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
                }
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(hoverState.hovered ? tint.opacity(0.14) : Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(hoverState.hovered ? tint.opacity(0.4) : Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { hoverState.hovered = $0 }
    }
}

private struct RecentCaptureRow: View {
    let item: CaptureItem
    let onReveal: () -> Void
    let onCopy: () -> Void
    let onOpen: () -> Void

    @StateObject private var hoverState = HoverStateModel()

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: item.kind.symbolName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(item.kind == .video ? .red : (item.kind == .gif ? .purple : .blue))
                .frame(width: 24, height: 24)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 1) {
                Text(item.fileURL.lastPathComponent)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 5) {
                    Text(item.displayBadgeLabel)
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.secondary)
                    Text("•")
                        .foregroundStyle(.tertiary)
                    Text(item.dimensionsText)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    if let dur = item.formattedDuration {
                        Text("• \(dur)")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer()

            HStack(spacing: 3) {
                Button(action: onCopy) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 10.5))
                        .frame(width: 22, height: 22)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .help("Copy")

                Button(action: onReveal) {
                    Image(systemName: "folder")
                        .font(.system(size: 10.5))
                        .frame(width: 22, height: 22)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .help("Reveal in Finder")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hoverState.hovered ? Color.primary.opacity(0.07) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onOpen()
        }
        .onHover { hoverState.hovered = $0 }
    }
}
