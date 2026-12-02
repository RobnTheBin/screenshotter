import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import ScreenshotterCore

private func makeSolidImage(width: Int, height: Int, r: CGFloat, g: CGFloat, b: CGFloat) -> CGImage {
    let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.setFillColor(CGColor(red: r, green: g, blue: b, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return ctx.makeImage()!
}

@Suite("ScreenshotterCore Tests")
struct ScreenshotterCoreTests {

    @Test("Monthly folder path organizes captures by month")
    func monthlyFolderPaths() throws {
        let storage = CaptureStorageManager()
        let base = URL(fileURLWithPath: "/tmp/screenshotter-unit-test-base", isDirectory: true)

        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 2
        comps.hour = 13
        comps.minute = 45
        comps.second = 10
        let date = try #require(Calendar(identifier: .gregorian).date(from: comps))

        let dashURL = storage.monthFolderURL(baseFolder: base, date: date, format: .yearDashMonth)
        #expect(dashURL.lastPathComponent == "2026-12")

        let slashURL = storage.monthFolderURL(baseFolder: base, date: date, format: .yearSlashMonth)
        #expect(slashURL.path.hasSuffix("/2026/12"))

        let namedURL = storage.monthFolderURL(baseFolder: base, date: date, format: .yearMonthName)
        #expect(namedURL.lastPathComponent == "2026-12 (December)")
    }

    @Test("Saving PNG creates monthly folder and avoids filename collisions")
    func savePNGCreatesMonthlyFolderAndDeduplicates() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScreenshotterTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storage = CaptureStorageManager()
        let image = makeSolidImage(width: 120, height: 80, r: 0.2, g: 0.5, b: 0.9)
        let fixedDate = Date(timeIntervalSince1970: 1_796_215_500)

        let item1 = try storage.savePNG(image: image, baseFolder: tempDir, date: fixedDate)
        let item2 = try storage.savePNG(image: image, baseFolder: tempDir, date: fixedDate)

        #expect(FileManager.default.fileExists(atPath: item1.fileURL.path))
        #expect(FileManager.default.fileExists(atPath: item2.fileURL.path))
        #expect(item1.fileURL != item2.fileURL)
        #expect(item2.fileURL.lastPathComponent.contains("_2.png"))
        #expect(item1.pixelWidth == 120)
        #expect(item1.pixelHeight == 80)
        #expect(item1.fileSizeBytes > 0)
    }

    @Test("Drawing shortcuts match spec and reserve G and V for recording")
    func annotationToolShortcuts() {
        #expect(AnnotationTool.tool(forKey: "a") == .arrow)
        #expect(AnnotationTool.tool(forKey: "A") == .arrow)
        #expect(AnnotationTool.tool(forKey: "f") == .freehand)
        #expect(AnnotationTool.tool(forKey: "r") == .rectangle)
        #expect(AnnotationTool.tool(forKey: "c") == .circle)
        #expect(AnnotationTool.tool(forKey: "t") == .text)
        #expect(AnnotationTool.tool(forKey: "l") == .line)
        #expect(AnnotationTool.tool(forKey: "h") == .highlighter)
        #expect(AnnotationTool.tool(forKey: "b") == .blur)
        #expect(AnnotationTool.tool(forKey: "n") == .step)
        #expect(AnnotationTool.tool(forKey: "s") == .select)

        // G and V must remain strictly reserved for GIF and Video recording
        #expect(AnnotationTool.tool(forKey: "g") == nil)
        #expect(AnnotationTool.tool(forKey: "G") == nil)
        #expect(AnnotationTool.tool(forKey: "v") == nil)
        #expect(AnnotationTool.tool(forKey: "V") == nil)
    }

    @Test("AnnotationRenderer crops at Retina 2x and composites all tools")
    func annotationRendererCompositesRetinaImage() throws {
        let renderer = AnnotationRenderer()
        // Simulated 2x Retina display: 400x300 points -> 800x600 pixels
        let backdrop = makeSolidImage(width: 800, height: 600, r: 0.95, g: 0.95, b: 0.95)
        let selection = CGRect(x: 50, y: 50, width: 200, height: 150)

        let annotations: [AnnotationItem] = [
            AnnotationItem(tool: .arrow, color: .red, lineWidth: 4, start: CGPoint(x: 70, y: 70), end: CGPoint(x: 200, y: 160)),
            AnnotationItem(tool: .rectangle, color: .blue, lineWidth: 3, start: CGPoint(x: 60, y: 60), end: CGPoint(x: 130, y: 120)),
            AnnotationItem(tool: .circle, color: .green, lineWidth: 3, start: CGPoint(x: 140, y: 70), end: CGPoint(x: 220, y: 140)),
            AnnotationItem(tool: .freehand, color: .purple, lineWidth: 3, points: [CGPoint(x: 65, y: 170), CGPoint(x: 95, y: 185), CGPoint(x: 135, y: 175)]),
            AnnotationItem(tool: .highlighter, color: .yellow, lineWidth: 4, points: [CGPoint(x: 60, y: 140), CGPoint(x: 180, y: 140)]),
            AnnotationItem(tool: .text, color: .black, start: CGPoint(x: 70, y: 90), text: "Hello"),
            AnnotationItem(tool: .blur, color: .black, start: CGPoint(x: 180, y: 150), end: CGPoint(x: 230, y: 185)),
            AnnotationItem(tool: .step, color: .orange, start: CGPoint(x: 100, y: 100), stepNumber: 1)
        ]

        let output = try #require(
            renderer.renderCroppedImage(
                fullImage: backdrop,
                canvasPointSize: CGSize(width: 400, height: 300),
                selectionRect: selection,
                annotations: annotations
            )
        )

        #expect(output.width == 400)
        #expect(output.height == 300)
    }

    @Test("GifEncoder produces multi-frame animated GIF and scales large frames")
    func gifEncoderWritesAnimatedGif() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let f1 = makeSolidImage(width: 320, height: 180, r: 1, g: 0.2, b: 0.2)
        let f2 = makeSolidImage(width: 320, height: 180, r: 0.2, g: 0.8, b: 0.3)
        let f3 = makeSolidImage(width: 320, height: 180, r: 0.2, g: 0.4, b: 1)

        let scaled = GifEncoder.scaledImage(f1, maxWidth: 160)
        #expect(scaled.width == 160)
        #expect(scaled.height == 90)

        let encoder = GifEncoder()
        try encoder.encode(
            frames: [
                GifFrame(image: scaled, delaySeconds: 0.1),
                GifFrame(image: GifEncoder.scaledImage(f2, maxWidth: 160), delaySeconds: 0.1),
                GifFrame(image: GifEncoder.scaledImage(f3, maxWidth: 160), delaySeconds: 0.1)
            ],
            to: tempURL
        )

        #expect(FileManager.default.fileExists(atPath: tempURL.path))
        let source = try #require(CGImageSourceCreateWithURL(tempURL as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == 3)
    }

    @Test("SettingsStore persists custom settings and respects defaults")
    @MainActor
    func settingsStorePersistence() {
        let suiteName = "com.screenshotter.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store1 = SettingsStore(defaults: defaults)
        #expect(store1.data.showThumbnailOverlay == true)
        #expect(store1.data.thumbnailCorner == .bottomRight)
        #expect(store1.data.copyToClipboard == true)
        #expect(store1.data.thumbnailLeftClickAction == .revealInFinder)

        store1.data.thumbnailCorner = .topLeft
        store1.data.thumbnailSize = .large
        store1.data.thumbnailDurationSeconds = 15
        store1.data.thumbnailMiddleClickAction = .moveToTrash
        store1.data.copyToClipboard = false

        let store2 = SettingsStore(defaults: defaults)
        #expect(store2.data.thumbnailCorner == .topLeft)
        #expect(store2.data.thumbnailSize == .large)
        #expect(store2.data.thumbnailDurationSeconds == 15)
        #expect(store2.data.thumbnailMiddleClickAction == .moveToTrash)
        #expect(store2.data.copyToClipboard == false)
    }
}
