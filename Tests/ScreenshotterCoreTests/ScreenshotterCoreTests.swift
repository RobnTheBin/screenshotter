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

    @Test("AnnotationRenderer renders annotations crossing into selection and tolerates outside annotations")
    func annotationRendererSupportsOutsideAnnotations() throws {
        let renderer = AnnotationRenderer()
        let backdrop = makeSolidImage(width: 800, height: 600, r: 0.95, g: 0.95, b: 0.95)
        let selection = CGRect(x: 100, y: 100, width: 200, height: 150)

        let crossingArrow = AnnotationItem(
            tool: .arrow,
            color: .red,
            lineWidth: 6,
            start: CGPoint(x: 30, y: 175),
            end: CGPoint(x: 200, y: 175)
        )
        let whollyOutsideRect = AnnotationItem(
            tool: .rectangle,
            color: .blue,
            lineWidth: 4,
            start: CGPoint(x: 10, y: 10),
            end: CGPoint(x: 60, y: 60)
        )

        let output = try #require(
            renderer.renderCroppedImage(
                fullImage: backdrop,
                canvasPointSize: CGSize(width: 400, height: 300),
                selectionRect: selection,
                annotations: [crossingArrow, whollyOutsideRect]
            )
        )

        #expect(output.width == 400)
        #expect(output.height == 300)

        let width = output.width
        let height = output.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let ctx = try #require(
            CGContext(
                data: &pixels,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        ctx.draw(output, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Canvas (150, 175) -> cropped pixel (100, 150) lies on the arrow shaft entering from outside.
        let shaftIdx = (150 * width + 100) * 4
        #expect(pixels[shaftIdx] > 200)
        #expect(pixels[shaftIdx + 1] < 100)
        #expect(pixels[shaftIdx + 2] < 100)

        // Corner pixel (10, 10) remains near the original light gray backdrop.
        let cornerIdx = (10 * width + 10) * 4
        #expect(pixels[cornerIdx] > 230)
        #expect(pixels[cornerIdx + 1] > 230)
        #expect(pixels[cornerIdx + 2] > 230)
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
        #expect(store1.data.videoFPS == 30)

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

    @Test("Re-selecting active drawing tool toggles back to Select / Edit")
    func annotationToolToggleBehavior() {
        #expect(AnnotationTool.arrow.toggled(from: .select) == .arrow)
        #expect(AnnotationTool.arrow.toggled(from: .arrow) == .select)
        #expect(AnnotationTool.freehand.toggled(from: .arrow) == .freehand)
        #expect(AnnotationTool.freehand.toggled(from: .freehand) == .select)
        #expect(AnnotationTool.select.toggled(from: .select) == .select)
        #expect(AnnotationTool.select.toggled(from: .rectangle) == .select)
    }

    @Test("AnnotationItem supports hit-testing, moving, and handle resizing")
    func annotationItemEditingAndHitTesting() {
        var arrow = AnnotationItem(
            tool: .arrow,
            color: .red,
            lineWidth: 4,
            start: CGPoint(x: 20, y: 20),
            end: CGPoint(x: 120, y: 20)
        )
        #expect(arrow.hitTest(point: CGPoint(x: 70, y: 24)))
        #expect(!arrow.hitTest(point: CGPoint(x: 70, y: 80)))
        #expect(arrow.hitTestHandle(at: CGPoint(x: 122, y: 21)) == .end)
        #expect(arrow.hitTestHandle(at: CGPoint(x: 21, y: 19)) == .start)

        let originalArrow = arrow
        arrow.applyHandleDrag(handle: .end, to: CGPoint(x: 180, y: 60), original: originalArrow)
        #expect(arrow.start.cgPoint == CGPoint(x: 20, y: 20))
        #expect(arrow.end.cgPoint == CGPoint(x: 180, y: 60))

        arrow.translate(dx: 10, dy: 15)
        #expect(arrow.start.cgPoint == CGPoint(x: 30, y: 35))
        #expect(arrow.end.cgPoint == CGPoint(x: 190, y: 75))

        var rect = AnnotationItem(
            tool: .rectangle,
            color: .blue,
            lineWidth: 3,
            start: CGPoint(x: 50, y: 50),
            end: CGPoint(x: 150, y: 120)
        )
        #expect(rect.hitTest(point: CGPoint(x: 52, y: 85)))
        #expect(!rect.hitTest(point: CGPoint(x: 100, y: 85)))
        #expect(rect.hitTestHandle(at: CGPoint(x: 151, y: 121)) == .bottomRight)

        let originalRect = rect
        rect.applyHandleDrag(handle: .bottomRight, to: CGPoint(x: 200, y: 160), original: originalRect)
        #expect(rect.boundingRect == CGRect(x: 50, y: 50, width: 150, height: 110))

        let freehand = AnnotationItem(
            tool: .freehand,
            color: .green,
            lineWidth: 4,
            points: [CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 40), CGPoint(x: 110, y: 20)]
        )
        #expect(freehand.editableHandles.isEmpty)
        #expect(freehand.hitTest(point: CGPoint(x: 60, y: 41)))
        #expect(!freehand.hitTest(point: CGPoint(x: 60, y: 120)))
    }

    @Test("AnnotationItem group bounds, resizing, and proportional transforms")
    func annotationGroupTransformHelpers() throws {
        let arrow = AnnotationItem(
            tool: .arrow,
            color: .red,
            lineWidth: 4,
            start: CGPoint(x: 20, y: 30),
            end: CGPoint(x: 100, y: 70)
        )
        let rect = AnnotationItem(
            tool: .rectangle,
            color: .blue,
            lineWidth: 3,
            start: CGPoint(x: 60, y: 20),
            end: CGPoint(x: 160, y: 120)
        )
        let freehand = AnnotationItem(
            tool: .freehand,
            color: .green,
            lineWidth: 4,
            points: [CGPoint(x: 40, y: 80), CGPoint(x: 120, y: 100)]
        )
        let text = AnnotationItem(
            tool: .text,
            color: .black,
            lineWidth: 4,
            start: CGPoint(x: 80, y: 50),
            end: CGPoint(x: 80, y: 50),
            text: "Note",
            fontSize: 20
        )

        #expect(AnnotationItem.groupBounds(of: []) == nil)

        let items = [arrow, rect, freehand, text]
        let origBounds = try #require(
            AnnotationItem.groupBounds(of: items) { _, fontSize in
                CGSize(width: 40, height: fontSize * 1.2)
            }
        )
        #expect(origBounds.minX <= 20)
        #expect(origBounds.minY <= 20)
        #expect(origBounds.maxX >= 160)
        #expect(origBounds.maxY >= 120)

        let freeResized = AnnotationItem.resizedGroupBounds(
            from: origBounds,
            handle: .bottomRight,
            to: CGPoint(x: origBounds.minX + origBounds.width * 2.0, y: origBounds.minY + origBounds.height * 1.5),
            shiftHeld: false
        )
        #expect(abs(freeResized.width - origBounds.width * 2.0) < 0.01)
        #expect(abs(freeResized.height - origBounds.height * 1.5) < 0.01)
        #expect(freeResized.origin == origBounds.origin)

        let uniformResized = AnnotationItem.resizedGroupBounds(
            from: origBounds,
            handle: .bottomRight,
            to: CGPoint(x: origBounds.minX + origBounds.width * 2.0, y: origBounds.minY + origBounds.height * 1.25),
            shiftHeld: true
        )
        #expect(abs(uniformResized.width - origBounds.width * 2.0) < 0.01)
        #expect(abs(uniformResized.height - origBounds.height * 2.0) < 0.01)

        var scaledArrow = arrow
        scaledArrow.applyGroupTransform(from: origBounds, to: uniformResized, original: arrow)
        #expect(abs((scaledArrow.end.x - scaledArrow.start.x) - (arrow.end.x - arrow.start.x) * 2.0) < 0.01)
        #expect(abs((scaledArrow.end.y - scaledArrow.start.y) - (arrow.end.y - arrow.start.y) * 2.0) < 0.01)

        var scaledFreehand = freehand
        scaledFreehand.applyGroupTransform(from: origBounds, to: uniformResized, original: freehand)
        #expect(scaledFreehand.points.count == 2)
        #expect(abs((scaledFreehand.points[1].x - scaledFreehand.points[0].x) - 160.0) < 0.01)

        var scaledText = text
        scaledText.applyGroupTransform(from: origBounds, to: uniformResized, original: text)
        #expect(abs(scaledText.fontSize - 40.0) < 0.01)
    }

    @Test("Text annotations scale from selection corners and support weight + background")
    func textAnnotationStyle() {
        let text = AnnotationItem(
            tool: .text,
            color: .red,
            start: CGPoint(x: 100, y: 100),
            end: CGPoint(x: 100, y: 100),
            text: "Hello world",
            fontSize: 20
        )
        #expect(text.editableHandles.count == 4)

        let original = text.textSelectionRect
        var scaled = text
        scaled.applyHandleDrag(
            handle: .bottomRight,
            to: CGPoint(x: original.minX + original.width * 2, y: original.minY + original.height * 2),
            original: text
        )
        #expect(abs(scaled.fontSize - 40) < 0.01)
        // Opposite (top-left) corner stays pinned.
        #expect(abs(scaled.textSelectionRect.minX - original.minX) < 0.01)
        #expect(abs(scaled.textSelectionRect.minY - original.minY) < 0.01)

        var shrunk = text
        shrunk.applyHandleDrag(handle: .topLeft, to: CGPoint(x: original.maxX - 1, y: original.maxY - 1), original: text)
        #expect(shrunk.fontSize == AnnotationTextLayout.minFontSize)
        #expect(abs(shrunk.textSelectionRect.maxX - original.maxX) < 0.01)
        #expect(abs(shrunk.textSelectionRect.maxY - original.maxY) < 0.01)

        let regularWidth = AnnotationTextLayout.textSize("Hello", fontSize: 20, weight: .regular).width
        let heavyWidth = AnnotationTextLayout.textSize("Hello", fontSize: 20, weight: .heavy).width
        #expect(heavyWidth > regularWidth)

        var withBackground = text
        withBackground.backgroundColor = .black
        #expect(withBackground.visualBounds().contains(text.visualBounds()))
        #expect(withBackground.visualBounds().width > text.visualBounds().width)
    }

    @Test("GifEncoder coalesces duplicate frames and preserves total delay")
    func gifEncoderCoalescesDuplicateFrames() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-coalesce-\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let base = makeSolidImage(width: 120, height: 80, r: 0.15, g: 0.35, b: 0.85)
        let changed = makeSolidImage(width: 120, height: 80, r: 0.9, g: 0.25, b: 0.2)

        let frames = [
            GifFrame(image: base, delaySeconds: 0.10),
            GifFrame(image: base, delaySeconds: 0.10),
            GifFrame(image: base, delaySeconds: 0.10),
            GifFrame(image: base, delaySeconds: 0.10),
            GifFrame(image: changed, delaySeconds: 0.15)
        ]

        let encoder = GifEncoder()
        try encoder.encode(frames: frames, to: tempURL, loopCount: 0, quality: .balanced)

        let source = try #require(CGImageSourceCreateWithURL(tempURL as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == 2)

        var totalDelay = 0.0
        for idx in 0..<2 {
            let decoded = try #require(CGImageSourceCreateImageAtIndex(source, idx, nil))
            #expect(decoded.width == 120)
            #expect(decoded.height == 80)

            let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, idx, nil) as? [CFString: Any])
            let gifDict = try #require(props[kCGImagePropertyGIFDictionary] as? [CFString: Any])
            let delay = (gifDict[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                ?? (gifDict[kCGImagePropertyGIFDelayTime] as? Double)
                ?? 0.0
            totalDelay += delay
        }

        #expect(abs(totalDelay - 0.55) < 0.03)
    }

    @Test("GifEncoder compresses across compact, balanced, and high qualities with valid decode")
    func gifEncoderQualityTiersCompressAndDecode() throws {
        func makeGradientPatternImage(width: Int, height: Int, shift: Int) -> CGImage {
            var pixels = [UInt8](repeating: 255, count: width * height * 4)
            for y in 0..<height {
                for x in 0..<width {
                    let offset = (y * width + x) * 4
                    let r = UInt8((x * 255 / max(1, width - 1) + shift * 7) % 256)
                    let g = UInt8((y * 255 / max(1, height - 1) + shift * 5) % 256)
                    let b = UInt8(((x ^ y) + shift * 17) % 256)
                    pixels[offset] = r
                    pixels[offset + 1] = g
                    pixels[offset + 2] = b
                    pixels[offset + 3] = 255
                }
            }
            let ctx = CGContext(
                data: &pixels,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            return ctx.makeImage()!
        }

        let frames = (0..<6).map { idx in
            GifFrame(image: makeGradientPatternImage(width: 160, height: 100, shift: idx), delaySeconds: 0.08)
        }

        let encoder = GifEncoder()
        var fileSizes: [GifQuality: Int] = [:]

        for quality in GifQuality.allCases {
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("test-\(quality.rawValue)-\(UUID().uuidString).gif")
            defer { try? FileManager.default.removeItem(at: tempURL) }

            try encoder.encode(frames: frames, to: tempURL, loopCount: 0, quality: quality)

            let attrs = try FileManager.default.attributesOfItem(atPath: tempURL.path)
            let size = try #require(attrs[.size] as? Int)
            #expect(size > 0)
            fileSizes[quality] = size

            let source = try #require(CGImageSourceCreateWithURL(tempURL as CFURL, nil))
            let count = CGImageSourceGetCount(source)
            #expect(count >= 1 && count <= frames.count)
            for idx in 0..<count {
                let decoded = try #require(CGImageSourceCreateImageAtIndex(source, idx, nil))
                #expect(decoded.width == 160)
                #expect(decoded.height == 100)
            }
        }

        let compactSize = try #require(fileSizes[.compact])
        let highSize = try #require(fileSizes[.high])
        #expect(compactSize <= highSize)
    }

    @Test("AppSettingsData decodes legacy JSON and VideoQuality scales compression properly")
    func legacySettingsDecodingAndVideoQualityOrdering() throws {
        // Legacy JSON missing gifQuality and videoCodec
        let legacyJSON = """
        {
          "saveFolderPath": "/tmp/custom-captures",
          "monthFolderFormat": "yyyy/MM",
          "copyToClipboard": false,
          "playCaptureSound": false,
          "showCursorInRecordings": true,
          "fullscreenShortcut": { "keyCode": 20, "modifiers": 1572864 },
          "areaShortcut": { "keyCode": 21, "modifiers": 1572864 },
          "showThumbnailOverlay": true,
          "thumbnailCorner": "topRight",
          "thumbnailSize": "small",
          "thumbnailHideCondition": "manualOnly",
          "thumbnailDurationSeconds": 12.0,
          "dismissThumbnailAfterAction": true,
          "maxStackedThumbnails": 3,
          "thumbnailLeftClickAction": "openFile",
          "thumbnailMiddleClickAction": "copyFilePath",
          "thumbnailRightClickAction": "dismiss",
          "gifFPS": 15,
          "gifMaxWidth": 1280,
          "videoFPS": 30,
          "videoQuality": "compact"
        }
        """

        let decoded = try JSONDecoder().decode(AppSettingsData.self, from: Data(legacyJSON.utf8))
        #expect(decoded.saveFolderPath == "/tmp/custom-captures")
        #expect(decoded.copyToClipboard == false)
        #expect(decoded.playCaptureSound == false)
        #expect(decoded.thumbnailCorner == .topRight)
        #expect(decoded.gifFPS == 15)
        #expect(decoded.gifMaxWidth == 1280)
        #expect(decoded.videoQuality == .compact)
        // Missing fields fall back to defaults
        #expect(decoded.gifQuality == .balanced)
        #expect(decoded.animatedFormat == .gif)
        #expect(decoded.videoCodec == .hevc)
        #expect(decoded.videoScale == .balanced15x)
        #expect(decoded.recordingShortcut == .defaultRecording)
        #expect(HotkeyCombo.defaultRecording.displayString == "⌃⇧5")
        #expect(decoded.commentaryShortcut == .defaultCommentary)
        #expect(HotkeyCombo.defaultCommentary.displayString == "⌃⇧6")

        // CaptureItem displayBadgeLabel distinguishes animated HEIC from GIF
        let heicItem = CaptureItem(
            fileURL: URL(fileURLWithPath: "/tmp/Recording_2026-12-02_12-00-00.heics"),
            kind: .gif,
            pixelWidth: 320,
            pixelHeight: 180
        )
        let gifItem = CaptureItem(
            fileURL: URL(fileURLWithPath: "/tmp/Recording_2026-12-02_12-00-00.gif"),
            kind: .gif,
            pixelWidth: 320,
            pixelHeight: 180
        )
        #expect(heicItem.displayBadgeLabel == "HEIC")
        #expect(gifItem.displayBadgeLabel == "GIF")

        // VideoQuality compression ordering & bitrate scaling
        #expect(VideoQuality.compact.hevcQuality < VideoQuality.balanced.hevcQuality)
        #expect(VideoQuality.balanced.hevcQuality < VideoQuality.high.hevcQuality)
        #expect(VideoQuality.compact.maxDimension < VideoQuality.balanced.maxDimension)
        #expect(VideoQuality.balanced.maxDimension < VideoQuality.high.maxDimension)

        let compact1080 = VideoQuality.compact.h264TargetBitrate(width: 1920, height: 1080, fps: 30)
        let balanced1080 = VideoQuality.balanced.h264TargetBitrate(width: 1920, height: 1080, fps: 30)
        let high1080 = VideoQuality.high.h264TargetBitrate(width: 1920, height: 1080, fps: 30)
        #expect(compact1080 < balanced1080)
        #expect(balanced1080 < high1080)

        let balanced30 = VideoQuality.balanced.h264TargetBitrate(width: 1920, height: 1080, fps: 30)
        let balanced60 = VideoQuality.balanced.h264TargetBitrate(width: 1920, height: 1080, fps: 60)
        #expect(balanced60 > balanced30)

        let tiny = VideoQuality.compact.h264TargetBitrate(width: 16, height: 16, fps: 1)
        #expect(tiny == VideoQuality.compact.h264MinBitrate)

        let huge = VideoQuality.high.h264TargetBitrate(width: 7680, height: 4320, fps: 120)
        #expect(huge == VideoQuality.high.h264MaxBitrate)
    }

    @Test("GifEncoder applies motion-adaptive scroll thinning for balanced but preserves all frames for high")
    func gifEncoderMotionAdaptiveScrollThinning() throws {
        func makeScrollingUIImage(width: Int, height: Int, scrollOffset: Int) -> CGImage {
            let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            // Light background
            ctx.setFillColor(CGColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

            // Alternating high-contrast stripes scrolling vertically across the full frame
            let bandHeight = 14
            for row in -2..<(height / bandHeight + 3) {
                let y = row * bandHeight + (scrollOffset % (bandHeight * 2))
                if row % 2 == 0 {
                    ctx.setFillColor(CGColor(red: 0.12, green: 0.35, blue: 0.82, alpha: 1))
                } else {
                    ctx.setFillColor(CGColor(red: 0.88, green: 0.28, blue: 0.18, alpha: 1))
                }
                ctx.fill(CGRect(x: 8, y: y, width: width - 16, height: bandHeight - 3))
            }
            return ctx.makeImage()!
        }

        let width = 160
        let height = 120
        let frames = (0..<12).map { idx in
            GifFrame(image: makeScrollingUIImage(width: width, height: height, scrollOffset: idx * 7), delaySeconds: 0.08)
        }

        let encoder = GifEncoder()

        // Balanced: should thin scrolling frames while preserving total delay (~0.96s)
        let balancedURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-scroll-balanced-\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at: balancedURL) }

        try encoder.encode(frames: frames, to: balancedURL, loopCount: 0, quality: .balanced)

        let balancedSource = try #require(CGImageSourceCreateWithURL(balancedURL as CFURL, nil))
        let balancedCount = CGImageSourceGetCount(balancedSource)
        #expect(balancedCount < 12)
        #expect(balancedCount >= 2)

        var balancedTotalDelay = 0.0
        for idx in 0..<balancedCount {
            let decoded = try #require(CGImageSourceCreateImageAtIndex(balancedSource, idx, nil))
            #expect(decoded.width == width)
            #expect(decoded.height == height)
            let props = try #require(CGImageSourceCopyPropertiesAtIndex(balancedSource, idx, nil) as? [CFString: Any])
            let gifDict = try #require(props[kCGImagePropertyGIFDictionary] as? [CFString: Any])
            let delay = (gifDict[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                ?? (gifDict[kCGImagePropertyGIFDelayTime] as? Double)
                ?? 0.0
            balancedTotalDelay += delay
        }
        #expect(abs(balancedTotalDelay - 0.96) < 0.05)

        // High: allowsScrollThinning is false, so all 12 frames are preserved
        let highURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-scroll-high-\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at: highURL) }

        try encoder.encode(frames: frames, to: highURL, loopCount: 0, quality: .high)

        let highSource = try #require(CGImageSourceCreateWithURL(highURL as CFURL, nil))
        let highCount = CGImageSourceGetCount(highSource)
        #expect(highCount == 12)
        for idx in 0..<highCount {
            let decoded = try #require(CGImageSourceCreateImageAtIndex(highSource, idx, nil))
            #expect(decoded.width == width)
            #expect(decoded.height == height)
        }
    }

    @Test("GifEncoder encodes native animated HEIC (.heics), coalesces duplicates, and decodes cleanly")
    func gifEncoderWritesAnimatedHEIC() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-heics-\(UUID().uuidString).heics")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let f1 = makeSolidImage(width: 120, height: 80, r: 0.9, g: 0.2, b: 0.2)
        let f2 = makeSolidImage(width: 120, height: 80, r: 0.2, g: 0.75, b: 0.3)
        let f3 = makeSolidImage(width: 120, height: 80, r: 0.2, g: 0.35, b: 0.9)

        let frames = [
            GifFrame(image: f1, delaySeconds: 0.10),
            GifFrame(image: f1, delaySeconds: 0.10),
            GifFrame(image: f2, delaySeconds: 0.15),
            GifFrame(image: f3, delaySeconds: 0.15)
        ]

        let encoder = GifEncoder()
        try encoder.encodeAnimatedHEIC(frames: frames, to: tempURL, loopCount: 0, quality: .balanced)

        #expect(FileManager.default.fileExists(atPath: tempURL.path))
        let source = try #require(CGImageSourceCreateWithURL(tempURL as CFURL, nil))
        let count = CGImageSourceGetCount(source)
        #expect(count == 3)
        #expect(count < 4)

        var totalDelay = 0.0
        for idx in 0..<count {
            let decoded = try #require(CGImageSourceCreateImageAtIndex(source, idx, nil))
            #expect(decoded.width == 120)
            #expect(decoded.height == 80)

            let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, idx, nil) as? [CFString: Any])
            let heicsDict = try #require(props[kCGImagePropertyHEICSDictionary] as? [CFString: Any])
            let delay = (heicsDict[kCGImagePropertyHEICSUnclampedDelayTime] as? Double)
                ?? (heicsDict[kCGImagePropertyHEICSDelayTime] as? Double)
                ?? 0.0
            totalDelay += delay
        }

        #expect(abs(totalDelay - 0.50) < 0.05)
    }
}
