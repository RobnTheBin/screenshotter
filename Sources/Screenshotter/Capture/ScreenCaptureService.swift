import AppKit
import CoreGraphics
import Foundation
@preconcurrency import ScreenCaptureKit
import ScreenshotterCore

public enum ScreenCaptureError: Error, LocalizedError {
    case permissionDenied
    case displayNotFound
    case captureFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Screen Recording permission is required. Enable Screenshotter in System Settings → Privacy & Security → Screen & System Audio Recording. If it is already enabled after a rebuild, remove it (−), re-add Screenshotter.app (+), and reopen the app."
        case .displayNotFound:
            return "Could not locate the active display for capture."
        case .captureFailed(let message):
            return "Screen capture failed: \(message)"
        }
    }
}

public extension NSScreen {
    var displayID: CGDirectDisplayID? {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return CGDirectDisplayID(number.uint32Value)
    }

    static var screenUnderMouse: NSScreen {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens[0]
    }
}

@MainActor
public final class ScreenCaptureService {
    /// Content filters keyed by display. Querying `SCShareableContent` is the slowest part of a
    /// still capture (tens to hundreds of ms), and displays rarely change, so we reuse filters.
    private var cachedFilters: [CGDirectDisplayID: SCContentFilter] = [:]
    private var prewarmTask: Task<Void, Never>?
    private var screenObserver: NSObjectProtocol?

    public init() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.invalidateFilterCache()
                self?.prewarm()
            }
        }
    }

    /// Builds content filters for every screen ahead of time so the first capture is instant.
    public func prewarm() {
        guard hasScreenRecordingPermission(), prewarmTask == nil else { return }
        prewarmTask = Task { @MainActor [weak self] in
            defer { self?.prewarmTask = nil }
            for screen in NSScreen.screens {
                _ = try? await self?.cachedFilter(for: screen)
            }
        }
    }

    public func invalidateFilterCache() {
        cachedFilters.removeAll()
    }

    private func cachedFilter(for screen: NSScreen) async throws -> SCContentFilter {
        if let id = screen.displayID, let filter = cachedFilters[id] {
            return filter
        }
        let (display, filter, excludesSelf) = try await buildContentFilter(for: screen)
        // Only cache a filter that excludes our own windows (thumbnails, HUDs). If the app wasn't
        // listed yet, use this filter once and look again next time.
        if excludesSelf {
            cachedFilters[display.displayID] = filter
        }
        return filter
    }

    public func hasScreenRecordingPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    public func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public func makeContentFilter(for screen: NSScreen) async throws -> (SCDisplay, SCContentFilter) {
        let (display, filter, _) = try await buildContentFilter(for: screen)
        return (display, filter)
    }

    private func buildContentFilter(for screen: NSScreen) async throws -> (SCDisplay, SCContentFilter, Bool) {
        guard let targetDisplayID = screen.displayID else {
            throw ScreenCaptureError.displayNotFound
        }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            if !hasScreenRecordingPermission() {
                throw ScreenCaptureError.permissionDenied
            }
            throw ScreenCaptureError.captureFailed(error.localizedDescription)
        }

        guard let display = content.displays.first(where: { $0.displayID == targetDisplayID }) ?? content.displays.first else {
            throw ScreenCaptureError.displayNotFound
        }

        let currentPID = ProcessInfo.processInfo.processIdentifier
        let ownApps = content.applications.filter { $0.processID == currentPID }
        let filter = SCContentFilter(
            display: display,
            excludingApplications: ownApps,
            exceptingWindows: []
        )
        return (display, filter, !ownApps.isEmpty)
    }

    public func captureDisplay(_ screen: NSScreen, showsCursor: Bool = false) async throws -> CGImage {
        let usedCache = screen.displayID.map { cachedFilters[$0] != nil } ?? false
        let filter = try await cachedFilter(for: screen)
        do {
            return try await captureImage(screen, filter: filter, showsCursor: showsCursor)
        } catch {
            // A cached filter can go stale (display reconfigured); retry once with a fresh one.
            guard usedCache else { throw error }
            invalidateFilterCache()
            let fresh = try await cachedFilter(for: screen)
            return try await captureImage(screen, filter: fresh, showsCursor: showsCursor)
        }
    }

    private func captureImage(_ screen: NSScreen, filter: SCContentFilter, showsCursor: Bool) async throws -> CGImage {
        let scale = screen.backingScaleFactor
        let config = SCStreamConfiguration()
        config.width = max(1, Int((screen.frame.width * scale).rounded()))
        config.height = max(1, Int((screen.frame.height * scale).rounded()))
        config.showsCursor = showsCursor
        config.capturesAudio = false
        config.scalesToFit = true
        config.captureResolution = .best
        config.pixelFormat = kCVPixelFormatType_32BGRA

        do {
            return try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: config
            )
        } catch {
            if !hasScreenRecordingPermission() {
                throw ScreenCaptureError.permissionDenied
            }
            throw ScreenCaptureError.captureFailed(error.localizedDescription)
        }
    }
}
