import AppKit
import ApplicationServices
import CoreGraphics

/// Finds the window (and, with Accessibility access, the UI element) under a point of the area overlay.
///
/// Window frames are snapshotted when the overlay opens, so they match the frozen backdrop and are not
/// polluted by the overlay itself. Element frames are hit-tested live through the owning app's
/// accessibility tree, which is unaffected by our overlay window sitting on top.
@MainActor
final class ElementDetector {
    private struct WindowInfo {
        let pid: pid_t
        /// Global CoreGraphics coordinates (top-left origin of the main display).
        let frame: CGRect
    }

    private let screenFrame: CGRect
    /// Distance from the top of the global CG coordinate space to the top of this screen.
    private let screenTopInGlobal: CGFloat
    private var windows: [WindowInfo] = []
    private var appElements: [pid_t: AXUIElement] = [:]

    /// Only prompt for Accessibility access once per app launch.
    private static var didPromptForAccessibility = false

    init(screen: NSScreen) {
        screenFrame = screen.frame
        let mainHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        screenTopInGlobal = mainHeight - screen.frame.maxY
        windows = Self.snapshotWindows()
    }

    /// Whether element-level detection is available; otherwise only whole windows are detected.
    var canInspectElements: Bool { AXIsProcessTrusted() }

    /// Asks macOS for Accessibility access (once per launch) so individual UI elements can be detected.
    func requestAccessibilityIfNeeded() {
        guard !AXIsProcessTrusted(), !Self.didPromptForAccessibility else { return }
        Self.didPromptForAccessibility = true
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Returns the rect (in the overlay view's flipped, screen-local coordinates) to highlight at `point`.
    /// - Parameter windowsOnly: skip UI elements and return the whole window.
    func rect(at point: CGPoint, windowsOnly: Bool) -> CGRect? {
        let global = CGPoint(x: screenFrame.minX + point.x, y: screenTopInGlobal + point.y)
        let localBounds = CGRect(origin: .zero, size: screenFrame.size)

        guard let window = windows.first(where: { $0.frame.contains(global) }) else {
            return localBounds
        }

        var globalRect = window.frame
        if !windowsOnly, AXIsProcessTrusted(), let elementRect = elementFrame(pid: window.pid, at: global) {
            let clipped = elementRect.intersection(window.frame)
            if !clipped.isNull, clipped.width >= 4, clipped.height >= 4 {
                globalRect = clipped
            }
        }

        let local = CGRect(
            x: globalRect.minX - screenFrame.minX,
            y: globalRect.minY - screenTopInGlobal,
            width: globalRect.width,
            height: globalRect.height
        ).intersection(localBounds)
        return local.isNull || local.width < 4 || local.height < 4 ? nil : local.integral
    }

    // MARK: - Windows

    private static func snapshotWindows() -> [WindowInfo] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }

        // The list is ordered front to back.
        return list.compactMap { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  let layer = info[kCGWindowLayer as String] as? Int, layer >= 0, layer < 1000,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: boundsDict),
                  frame.width >= 8, frame.height >= 8
            else { return nil }

            let alpha = info[kCGWindowAlpha as String] as? Double ?? 1
            guard alpha > 0.01 else { return nil }

            let owner = info[kCGWindowOwnerName as String] as? String ?? ""
            if owner == "Window Server" || owner == "WindowManager" { return nil }

            return WindowInfo(pid: pid, frame: frame)
        }
    }

    // MARK: - Accessibility elements

    private func elementFrame(pid: pid_t, at global: CGPoint) -> CGRect? {
        let app = appElements[pid] ?? {
            let element = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(element, 0.1)
            appElements[pid] = element
            return element
        }()

        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(global.x), Float(global.y), &hit) == .success,
              var element = hit
        else { return nil }

        // Walk up from the deepest hit until we find an element with a usable frame around the point.
        for _ in 0..<12 {
            if let frame = Self.frame(of: element),
               frame.width >= 6, frame.height >= 6,
               frame.insetBy(dx: -1, dy: -1).contains(global) {
                return frame
            }
            guard let parent = Self.parent(of: element) else { break }
            element = parent
        }
        return nil
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        var positionRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let positionRef, let sizeRef,
              CFGetTypeID(positionRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID()
        else { return nil }

        var origin = CGPoint.zero
        var size = CGSize.zero
        // swiftlint:disable force_cast
        guard AXValueGetValue(positionRef as! AXValue, .cgPoint, &origin),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
        else { return nil }
        // swiftlint:enable force_cast
        return CGRect(origin: origin, size: size)
    }

    private static func parent(of element: AXUIElement) -> AXUIElement? {
        var parentRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &parentRef) == .success,
              let parentRef, CFGetTypeID(parentRef) == AXUIElementGetTypeID()
        else { return nil }
        // swiftlint:disable:next force_cast
        return (parentRef as! AXUIElement)
    }
}
