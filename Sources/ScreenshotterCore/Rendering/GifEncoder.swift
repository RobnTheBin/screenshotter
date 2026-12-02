import Foundation
import CoreGraphics
import ImageIO

public enum GifEncoderError: Error, LocalizedError {
    case noFrames
    case failedToCreateDestination(URL)
    case failedToFinalize(URL)

    public var errorDescription: String? {
        switch self {
        case .noFrames:
            return "Cannot create a GIF without any recorded frames."
        case .failedToCreateDestination(let url):
            return "Could not create GIF destination at \(url.path)."
        case .failedToFinalize(let url):
            return "Could not finalize GIF file at \(url.path)."
        }
    }
}

public struct GifFrame: Sendable {
    public let image: CGImage
    public let delaySeconds: Double

    public init(image: CGImage, delaySeconds: Double) {
        self.image = image
        self.delaySeconds = max(0.02, delaySeconds)
    }
}

public struct GifEncoder: Sendable {
    public init() {}

    /// Scales a CGImage proportionally so its width does not exceed `maxWidth` (0 disables scaling).
    public static func scaledImage(_ image: CGImage, maxWidth: Int) -> CGImage {
        guard maxWidth > 0, image.width > maxWidth else { return image }
        let ratio = Double(maxWidth) / Double(image.width)
        let targetWidth = maxWidth
        let targetHeight = max(1, Int((Double(image.height) * ratio).rounded()))

        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return image
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        return ctx.makeImage() ?? image
    }

    /// Writes an optimized animated GIF89a to `outputURL` with global median-cut palette,
    /// duplicate-frame coalescing, dirty-rect transparency, and LZW compression.
    public func encode(
        frames: [GifFrame],
        to outputURL: URL,
        loopCount: Int = 0,
        quality: GifQuality = .balanced
    ) throws {
        guard let firstFrame = frames.first else {
            throw GifEncoderError.noFrames
        }

        let width = firstFrame.image.width
        let height = firstFrame.image.height
        guard width > 0, height > 0 else {
            throw GifEncoderError.noFrames
        }

        // 1. Extract 8-bit RGBA (premultipliedLast, DeviceRGB) buffers for all frames.
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let bytesPerRow = width * 4
        let byteCount = bytesPerRow * height
        let drawRect = CGRect(x: 0, y: 0, width: width, height: height)

        var rawFrames: [(rgba: [UInt8], delaySeconds: Double)] = []
        rawFrames.reserveCapacity(frames.count)

        for frame in frames {
            var rgba = [UInt8](repeating: 0, count: byteCount)
            let drawn = rgba.withUnsafeMutableBytes { ptr -> Bool in
                guard let baseAddress = ptr.baseAddress,
                      let ctx = CGContext(
                          data: baseAddress,
                          width: width,
                          height: height,
                          bitsPerComponent: 8,
                          bytesPerRow: bytesPerRow,
                          space: colorSpace,
                          bitmapInfo: bitmapInfo
                      ) else {
                    return false
                }
                ctx.interpolationQuality = .high
                ctx.draw(frame.image, in: drawRect)
                return true
            }
            guard drawn else {
                throw GifEncoderError.failedToCreateDestination(outputURL)
            }
            rawFrames.append((rgba: rgba, delaySeconds: max(0.02, frame.delaySeconds)))
        }

        guard !rawFrames.isEmpty else {
            throw GifEncoderError.noFrames
        }

        // 2. Build global palette via 15-bit RGB555 histogram + median-cut box splitting.
        let pxCount = width * height
        var hist = [Int](repeating: 0, count: 32_768)
        let frameStride = max(1, rawFrames.count / 16)
        let pxStep = max(1, pxCount / 150_000)

        for frameIdx in stride(from: 0, to: rawFrames.count, by: frameStride) {
            let rgba = rawFrames[frameIdx].rgba
            rgba.withUnsafeBufferPointer { buf in
                var p = 0
                while p < pxCount {
                    let o = p &* 4
                    let key = (Int(buf[o] >> 3) << 10) | (Int(buf[o &+ 1] >> 3) << 5) | Int(buf[o &+ 2] >> 3)
                    hist[key] &+= 1
                    p &+= pxStep
                }
            }
        }

        struct HistEntry {
            let r: Int
            let g: Int
            let b: Int
            let count: Int
        }

        var entries: [HistEntry] = []
        entries.reserveCapacity(4096)
        for key in 0..<32_768 {
            let count = hist[key]
            if count > 0 {
                let r5 = (key >> 10) & 31
                let g5 = (key >> 5) & 31
                let b5 = key & 31
                let r8 = (r5 << 3) | (r5 >> 2)
                let g8 = (g5 << 3) | (g5 >> 2)
                let b8 = (b5 << 3) | (b5 >> 2)
                entries.append(HistEntry(r: r8, g: g8, b: b8, count: count))
            }
        }

        if entries.isEmpty {
            entries.append(HistEntry(r: 0, g: 0, b: 0, count: 1))
        }

        struct ColorBox {
            var entries: [HistEntry]
            var minR: Int
            var maxR: Int
            var minG: Int
            var maxG: Int
            var minB: Int
            var maxB: Int
            var totalCount: Int

            init(entries: [HistEntry]) {
                self.entries = entries
                var mnR = 255, mxR = 0
                var mnG = 255, mxG = 0
                var mnB = 255, mxB = 0
                var total = 0
                for e in entries {
                    if e.r < mnR { mnR = e.r }
                    if e.r > mxR { mxR = e.r }
                    if e.g < mnG { mnG = e.g }
                    if e.g > mxG { mxG = e.g }
                    if e.b < mnB { mnB = e.b }
                    if e.b > mxB { mxB = e.b }
                    total &+= e.count
                }
                self.minR = mnR
                self.maxR = mxR
                self.minG = mnG
                self.maxG = mxG
                self.minB = mnB
                self.maxB = mxB
                self.totalCount = total
            }

            var rRange: Int { maxR - minR }
            var gRange: Int { maxG - minG }
            var bRange: Int { maxB - minB }
            var maxRange: Int { max(rRange, max(gRange, bRange)) }
            var splitPriority: Int { maxRange &* totalCount }
        }

        let targetColors = max(1, min(255, quality.maxColors))
        var boxes: [ColorBox] = [ColorBox(entries: entries)]
        boxes.reserveCapacity(targetColors)

        while boxes.count < targetColors {
            var bestIdx = -1
            var bestScore = 0
            for i in 0..<boxes.count {
                let box = boxes[i]
                if box.entries.count > 1 {
                    let score = box.splitPriority
                    if score > bestScore {
                        bestScore = score
                        bestIdx = i
                    }
                }
            }
            guard bestIdx >= 0 else { break }

            var box = boxes.remove(at: bestIdx)
            let rSpan = box.rRange
            let gSpan = box.gRange
            let bSpan = box.bRange
            if rSpan >= gSpan && rSpan >= bSpan {
                box.entries.sort { $0.r < $1.r }
            } else if gSpan >= bSpan {
                box.entries.sort { $0.g < $1.g }
            } else {
                box.entries.sort { $0.b < $1.b }
            }

            let half = box.totalCount / 2
            var acc = 0
            var splitAt = 1
            for i in 0..<(box.entries.count - 1) {
                acc &+= box.entries[i].count
                if acc >= half {
                    splitAt = i + 1
                    break
                }
            }

            let left = Array(box.entries[..<splitAt])
            let right = Array(box.entries[splitAt...])
            boxes.append(ColorBox(entries: left))
            boxes.append(ColorBox(entries: right))
        }

        // Choose smallest power-of-2 Global Color Table size (tableBits in 2...8) >= boxes.count + 1.
        let minEntries = boxes.count + 1
        var tableBits = 2
        while (1 << tableBits) < minEntries && tableBits < 8 {
            tableBits += 1
        }
        let tableSize = 1 << tableBits
        let transparentIdx = UInt8(tableSize - 1)

        // Compute weighted RGB average per box.
        struct RGBCenter {
            let r: Int
            let g: Int
            let b: Int
        }

        var centers: [RGBCenter] = []
        centers.reserveCapacity(boxes.count)

        for box in boxes {
            var sumR = 0
            var sumG = 0
            var sumB = 0
            var total = 0
            for e in box.entries {
                sumR &+= e.r &* e.count
                sumG &+= e.g &* e.count
                sumB &+= e.b &* e.count
                total &+= e.count
            }
            let denom = max(1, total)
            let r = min(255, max(0, (sumR &+ denom / 2) / denom))
            let g = min(255, max(0, (sumG &+ denom / 2) / denom))
            let b = min(255, max(0, (sumB &+ denom / 2) / denom))
            centers.append(RGBCenter(r: r, g: g, b: b))
        }

        // Weighted k-means palette refinement (3 iterations) over RGB555 histogram entries.
        let centerCount = centers.count
        if centerCount > 1 {
            var sumR = [Int](repeating: 0, count: centerCount)
            var sumG = [Int](repeating: 0, count: centerCount)
            var sumB = [Int](repeating: 0, count: centerCount)
            var sumW = [Int](repeating: 0, count: centerCount)

            for _ in 0..<3 {
                for ci in 0..<centerCount {
                    sumR[ci] = 0
                    sumG[ci] = 0
                    sumB[ci] = 0
                    sumW[ci] = 0
                }
                for e in entries {
                    var bestIdx = 0
                    var bestDist = Int.max
                    for ci in 0..<centerCount {
                        let c = centers[ci]
                        let dr = e.r &- c.r
                        let dg = e.g &- c.g
                        let db = e.b &- c.b
                        let dist = 2 &* dr &* dr &+ 4 &* dg &* dg &+ db &* db
                        if dist < bestDist {
                            bestDist = dist
                            bestIdx = ci
                            if dist == 0 { break }
                        }
                    }
                    sumR[bestIdx] &+= e.r &* e.count
                    sumG[bestIdx] &+= e.g &* e.count
                    sumB[bestIdx] &+= e.b &* e.count
                    sumW[bestIdx] &+= e.count
                }
                for ci in 0..<centerCount {
                    let w = sumW[ci]
                    if w > 0 {
                        let r = min(255, max(0, (sumR[ci] &+ w / 2) / w))
                        let g = min(255, max(0, (sumG[ci] &+ w / 2) / w))
                        let b = min(255, max(0, (sumB[ci] &+ w / 2) / w))
                        centers[ci] = RGBCenter(r: r, g: g, b: b)
                    }
                }
            }
        }

        var globalColorTable = [UInt8](repeating: 0, count: tableSize * 3)
        for (i, c) in centers.enumerated() {
            globalColorTable[i * 3] = UInt8(c.r)
            globalColorTable[i * 3 + 1] = UInt8(c.g)
            globalColorTable[i * 3 + 2] = UInt8(c.b)
        }

        // Build 32,768-entry RGB555 -> palette index LUT.
        var lut = [UInt8](repeating: 0, count: 32_768)
        lut.withUnsafeMutableBufferPointer { lutPtr in
            centers.withUnsafeBufferPointer { cPtr in
                for r5 in 0..<32 {
                    let r8 = (r5 << 3) | (r5 >> 2)
                    let rShift = r5 << 10
                    for g5 in 0..<32 {
                        let g8 = (g5 << 3) | (g5 >> 2)
                        let rgShift = rShift | (g5 << 5)
                        for b5 in 0..<32 {
                            let b8 = (b5 << 3) | (b5 >> 2)
                            var bestIdx = 0
                            var bestDist = Int.max
                            for ci in 0..<centerCount {
                                let c = cPtr[ci]
                                let dr = r8 &- c.r
                                let dg = g8 &- c.g
                                let db = b8 &- c.b
                                let dist = 2 &* dr &* dr &+ 4 &* dg &* dg &+ db &* db
                                if dist < bestDist {
                                    bestDist = dist
                                    bestIdx = ci
                                    if dist == 0 { break }
                                }
                            }
                            lutPtr[rgShift | b5] = UInt8(bestIdx)
                        }
                    }
                }
            }
        }

        // Build pairwise color distance table.
        var distTable = [Int](repeating: 0, count: centerCount * centerCount)
        for i in 0..<centerCount {
            let ci = centers[i]
            let rowOff = i * centerCount
            for j in (i + 1)..<centerCount {
                let cj = centers[j]
                let dr = ci.r - cj.r
                let dg = ci.g - cj.g
                let db = ci.b - cj.b
                let dist = 2 * dr * dr + 4 * dg * dg + db * db
                distTable[rowOff + j] = dist
                distTable[j * centerCount + i] = dist
            }
        }

        // 3. Per-frame quantization + motion-adaptive thinning + LZW-aware transparency + lossy LZW encoding.
        struct PreparedFrame {
            let minX: Int
            let minY: Int
            let width: Int
            let height: Int
            let useTransparent: Bool
            let lzwBytes: [UInt8]
            var delaySeconds: Double
        }

        var canvas = [UInt8](repeating: 0, count: pxCount)
        var preparedFrames: [PreparedFrame] = []
        preparedFrames.reserveCapacity(rawFrames.count)

        let temporalToleranceSq = quality.temporalToleranceSq
        let lossyLZWDistSq = quality.lossyLZWDistSq
        var cur = [UInt8](repeating: 0, count: pxCount)
        var emittedBuffer = [UInt8](repeating: 0, count: pxCount)

        // Reusable LZW hash & trie tables
        var lzwKeys = [Int32](repeating: -1, count: 8192)
        var lzwValues = [Int16](repeating: 0, count: 8192)
        var headChild = [Int16](repeating: -1, count: 4096)
        var nextSibling = [Int16](repeating: -1, count: 4096)
        var childSymbol = [UInt8](repeating: 0, count: 4096)

        var consecutiveBigChanges = 0

        for (frameIdx, rawFrame) in rawFrames.enumerated() {
            let clampedDelay = max(0.02, min(655.35, rawFrame.delaySeconds))

            rawFrame.rgba.withUnsafeBufferPointer { rgbaPtr in
                lut.withUnsafeBufferPointer { lutPtr in
                    cur.withUnsafeMutableBufferPointer { curPtr in
                        for p in 0..<pxCount {
                            let o = p &* 4
                            let key = (Int(rgbaPtr[o] >> 3) << 10) | (Int(rgbaPtr[o &+ 1] >> 3) << 5) | Int(rgbaPtr[o &+ 2] >> 3)
                            curPtr[p] = lutPtr[key]
                        }
                    }
                }
            }

            if frameIdx == 0 {
                let lzwBytes = Self.encodeLossyLZW(
                    pixels: cur,
                    minCodeSize: tableBits,
                    centerCount: centerCount,
                    distTable: distTable,
                    lossyMaxDistSq: lossyLZWDistSq,
                    keys: &lzwKeys,
                    values: &lzwValues,
                    headChild: &headChild,
                    nextSibling: &nextSibling,
                    childSymbol: &childSymbol,
                    emittedOut: &emittedBuffer
                )
                canvas = emittedBuffer
                preparedFrames.append(
                    PreparedFrame(
                        minX: 0,
                        minY: 0,
                        width: width,
                        height: height,
                        useTransparent: false,
                        lzwBytes: lzwBytes,
                        delaySeconds: clampedDelay
                    )
                )
            } else {
                var minX = width
                var maxX = -1
                var minY = height
                var maxY = -1
                var changedPx = 0

                cur.withUnsafeBufferPointer { curPtr in
                    canvas.withUnsafeBufferPointer { canvasPtr in
                        distTable.withUnsafeBufferPointer { distPtr in
                            for y in 0..<height {
                                let rowStart = y &* width
                                for x in 0..<width {
                                    let p = rowStart &+ x
                                    let cIdx = curPtr[p]
                                    let prevIdx = canvasPtr[p]
                                    if cIdx != prevIdx {
                                        if temporalToleranceSq == 0 || distPtr[Int(cIdx) &* centerCount &+ Int(prevIdx)] > temporalToleranceSq {
                                            changedPx &+= 1
                                            if x < minX { minX = x }
                                            if x > maxX { maxX = x }
                                            if y < minY { minY = y }
                                            if y > maxY { maxY = y }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                if maxX < minX {
                    preparedFrames[preparedFrames.count - 1].delaySeconds += clampedDelay
                    consecutiveBigChanges = 0
                    continue
                }

                let sw = maxX - minX + 1
                let sh = maxY - minY + 1
                let isBigScroll = (sw * sh * 100 > pxCount * 50) && (changedPx * 100 > pxCount * 15)
                if quality.allowsScrollThinning && rawFrames.count >= 8 && frameIdx < rawFrames.count - 1 && isBigScroll {
                    consecutiveBigChanges += 1
                    if consecutiveBigChanges >= 2 && (consecutiveBigChanges % 2 == 0) && clampedDelay < 0.14 {
                        preparedFrames[preparedFrames.count - 1].delaySeconds += clampedDelay
                        continue
                    }
                } else if !isBigScroll {
                    consecutiveBigChanges = 0
                }

                // LZW-aware transparency optimization (gifsicle -O3 style)
                var subPixels = [UInt8](repeating: transparentIdx, count: sw * sh)
                cur.withUnsafeBufferPointer { curPtr in
                    canvas.withUnsafeBufferPointer { canvasPtr in
                        distTable.withUnsafeBufferPointer { distPtr in
                            subPixels.withUnsafeMutableBufferPointer { subPtr in
                                for y in minY...maxY {
                                    let rowStart = y &* width
                                    let subRowStart = (y &- minY) &* sw
                                    var lastEmitted = transparentIdx
                                    for x in minX...maxX {
                                        let p = rowStart &+ x
                                        let cIdx = curPtr[p]
                                        let prevIdx = canvasPtr[p]
                                        let changed = (cIdx != prevIdx) && (
                                            temporalToleranceSq == 0 ||
                                            distPtr[Int(cIdx) &* centerCount &+ Int(prevIdx)] > temporalToleranceSq
                                        )
                                        if changed {
                                            subPtr[subRowStart &+ (x &- minX)] = cIdx
                                            lastEmitted = cIdx
                                        } else if lastEmitted == prevIdx && lastEmitted != transparentIdx {
                                            subPtr[subRowStart &+ (x &- minX)] = prevIdx
                                        } else {
                                            lastEmitted = transparentIdx
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                var subEmittedOut = [UInt8](repeating: 0, count: sw * sh)
                let lzwBytes = Self.encodeLossyLZW(
                    pixels: subPixels,
                    minCodeSize: tableBits,
                    centerCount: centerCount,
                    distTable: distTable,
                    lossyMaxDistSq: lossyLZWDistSq,
                    keys: &lzwKeys,
                    values: &lzwValues,
                    headChild: &headChild,
                    nextSibling: &nextSibling,
                    childSymbol: &childSymbol,
                    emittedOut: &subEmittedOut
                )

                // Sync canvas bit-exact from actual emitted LZW symbols
                canvas.withUnsafeMutableBufferPointer { canvasPtr in
                    subEmittedOut.withUnsafeBufferPointer { emitPtr in
                        for sy in 0..<sh {
                            let rowStart = (minY &+ sy) &* width &+ minX
                            let subRowStart = sy &* sw
                            for sx in 0..<sw {
                                let emitted = emitPtr[subRowStart &+ sx]
                                if emitted != transparentIdx {
                                    canvasPtr[rowStart &+ sx] = emitted
                                }
                            }
                        }
                    }
                }

                preparedFrames.append(
                    PreparedFrame(
                        minX: minX,
                        minY: minY,
                        width: sw,
                        height: sh,
                        useTransparent: true,
                        lzwBytes: lzwBytes,
                        delaySeconds: clampedDelay
                    )
                )
            }
        }

        guard !preparedFrames.isEmpty else {
            throw GifEncoderError.noFrames
        }

        // 4. Serialize GIF89a using pre-encoded LZW streams (GCE delays reflect all coalescing).
        var data = Data()
        data.reserveCapacity(max(4096, preparedFrames.count * width * height / 4))

        // Header "GIF89a"
        data.append(contentsOf: [0x47, 0x49, 0x46, 0x38, 0x39, 0x61])

        // Logical Screen Descriptor
        Self.appendUInt16LE(UInt16(clamping: width), to: &data)
        Self.appendUInt16LE(UInt16(clamping: height), to: &data)
        let lsdPacked: UInt8 = 0x80 | 0x70 | UInt8(tableBits - 1)
        data.append(lsdPacked)
        data.append(0x00) // Background color index
        data.append(0x00) // Pixel aspect ratio

        // Global Color Table
        data.append(contentsOf: globalColorTable)

        // NETSCAPE2.0 Application Extension for looping when > 1 frame
        if preparedFrames.count > 1 {
            data.append(contentsOf: [
                0x21, 0xFF, 0x0B,
                0x4E, 0x45, 0x54, 0x53, 0x43, 0x41, 0x50, 0x45, 0x32, 0x2E, 0x30,
                0x03, 0x01
            ])
            Self.appendUInt16LE(UInt16(clamping: max(0, loopCount)), to: &data)
            data.append(0x00)
        }

        for frame in preparedFrames {
            // Graphic Control Extension
            let delayCS = UInt16(max(2, min(65535, Int((frame.delaySeconds * 100.0).rounded()))))
            let gcePacked: UInt8 = 0x04 | (frame.useTransparent ? 0x01 : 0x00)
            data.append(contentsOf: [0x21, 0xF9, 0x04, gcePacked])
            Self.appendUInt16LE(delayCS, to: &data)
            data.append(transparentIdx)
            data.append(0x00)

            // Image Descriptor
            data.append(0x2C)
            Self.appendUInt16LE(UInt16(clamping: frame.minX), to: &data)
            Self.appendUInt16LE(UInt16(clamping: frame.minY), to: &data)
            Self.appendUInt16LE(UInt16(clamping: frame.width), to: &data)
            Self.appendUInt16LE(UInt16(clamping: frame.height), to: &data)
            data.append(0x00)

            // Pre-encoded LZW Image Data
            data.append(contentsOf: frame.lzwBytes)
        }

        // GIF Trailer
        data.append(0x3B)

        do {
            try data.write(to: outputURL, options: .atomic)
        } catch {
            throw GifEncoderError.failedToFinalize(outputURL)
        }
    }

    /// Writes a native animated HEIC (.heics) sequence to `outputURL` with duplicate-frame coalescing.
    public func encodeAnimatedHEIC(
        frames: [GifFrame],
        to outputURL: URL,
        loopCount: Int = 0,
        quality: GifQuality = .balanced
    ) throws {
        guard let firstFrame = frames.first else {
            throw GifEncoderError.noFrames
        }

        let width = firstFrame.image.width
        let height = firstFrame.image.height
        guard width > 0, height > 0 else {
            throw GifEncoderError.noFrames
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let bytesPerRow = width * 4
        let byteCount = bytesPerRow * height
        let pxCount = width * height
        let drawRect = CGRect(x: 0, y: 0, width: width, height: height)

        var keptFrames: [(image: CGImage, delaySeconds: Double)] = []
        keptFrames.reserveCapacity(frames.count)
        var prevRGBA: [UInt8]?

        for frame in frames {
            let delay = max(0.02, frame.delaySeconds)
            var rgba = [UInt8](repeating: 0, count: byteCount)
            var normalizedImage: CGImage?
            let drawn = rgba.withUnsafeMutableBytes { ptr -> Bool in
                guard let baseAddress = ptr.baseAddress,
                      let ctx = CGContext(
                          data: baseAddress,
                          width: width,
                          height: height,
                          bitsPerComponent: 8,
                          bytesPerRow: bytesPerRow,
                          space: colorSpace,
                          bitmapInfo: bitmapInfo
                      ) else {
                    return false
                }
                ctx.interpolationQuality = .high
                ctx.draw(frame.image, in: drawRect)
                normalizedImage = ctx.makeImage()
                return true
            }
            guard drawn, let finalImage = normalizedImage else {
                throw GifEncoderError.failedToCreateDestination(outputURL)
            }

            if let prev = prevRGBA {
                let identical = rgba.withUnsafeBufferPointer { curPtr in
                    prev.withUnsafeBufferPointer { prevPtr in
                        for p in 0..<pxCount {
                            let o = p &* 4
                            if abs(Int(curPtr[o]) - Int(prevPtr[o])) > 3 ||
                               abs(Int(curPtr[o &+ 1]) - Int(prevPtr[o &+ 1])) > 3 ||
                               abs(Int(curPtr[o &+ 2]) - Int(prevPtr[o &+ 2])) > 3 {
                                return false
                            }
                        }
                        return true
                    }
                }
                if identical {
                    keptFrames[keptFrames.count - 1].delaySeconds += delay
                    continue
                }
            }

            keptFrames.append((image: finalImage, delaySeconds: delay))
            prevRGBA = rgba
        }

        guard !keptFrames.isEmpty else {
            throw GifEncoderError.noFrames
        }

        guard let destination = CGImageDestinationCreateWithURL(
            outputURL as CFURL,
            "public.heics" as CFString,
            keptFrames.count,
            nil
        ) else {
            throw GifEncoderError.failedToCreateDestination(outputURL)
        }

        let containerProperties: [CFString: Any] = [
            kCGImagePropertyHEICSDictionary: [
                kCGImagePropertyHEICSLoopCount: max(0, loopCount)
            ]
        ]
        CGImageDestinationSetProperties(destination, containerProperties as CFDictionary)

        for frame in keptFrames {
            let frameProperties: [CFString: Any] = [
                kCGImagePropertyHEICSDictionary: [
                    kCGImagePropertyHEICSDelayTime: frame.delaySeconds,
                    kCGImagePropertyHEICSUnclampedDelayTime: frame.delaySeconds
                ],
                kCGImageDestinationLossyCompressionQuality: quality.heicCompressionQuality
            ]
            CGImageDestinationAddImage(destination, frame.image, frameProperties as CFDictionary)
        }

        guard CGImageDestinationFinalize(destination) else {
            throw GifEncoderError.failedToFinalize(outputURL)
        }
    }

    private static func appendUInt16LE(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }

    private static func encodeLossyLZW(
        pixels: [UInt8],
        minCodeSize: Int,
        centerCount: Int,
        distTable: [Int],
        lossyMaxDistSq: Int,
        keys: inout [Int32],
        values: inout [Int16],
        headChild: inout [Int16],
        nextSibling: inout [Int16],
        childSymbol: inout [UInt8],
        emittedOut: inout [UInt8]
    ) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(max(64, pixels.count / 3))
        out.append(UInt8(minCodeSize))

        if emittedOut.count != pixels.count {
            emittedOut = [UInt8](repeating: 0, count: pixels.count)
        }

        let clearCode = 1 << minCodeSize
        let eoiCode = clearCode + 1
        var codeSize = minCodeSize + 1
        var nextCode = eoiCode + 1

        var bitBuffer: UInt32 = 0
        var bitCount = 0
        var block = [UInt8](repeating: 0, count: 256)
        var blockLen = 0

        @inline(__always)
        func flushBlock() {
            if blockLen > 0 {
                block[0] = UInt8(blockLen)
                out.append(contentsOf: block[0...blockLen])
                blockLen = 0
            }
        }

        @inline(__always)
        func emitCode(_ code: Int, size: Int) {
            bitBuffer |= UInt32(code) << bitCount
            bitCount += size
            while bitCount >= 8 {
                blockLen += 1
                block[blockLen] = UInt8(bitBuffer & 0xFF)
                bitBuffer >>= 8
                bitCount -= 8
                if blockLen == 255 {
                    flushBlock()
                }
            }
        }

        keys.withUnsafeMutableBufferPointer { ptr in
            ptr.update(repeating: -1)
        }
        headChild.withUnsafeMutableBufferPointer { ptr in
            ptr.update(repeating: -1)
        }
        emitCode(clearCode, size: codeSize)

        if !pixels.isEmpty {
            pixels.withUnsafeBufferPointer { pxPtr in
                distTable.withUnsafeBufferPointer { distPtr in
                    keys.withUnsafeMutableBufferPointer { keyPtr in
                        values.withUnsafeMutableBufferPointer { valPtr in
                            headChild.withUnsafeMutableBufferPointer { headPtr in
                                nextSibling.withUnsafeMutableBufferPointer { nextPtr in
                                    childSymbol.withUnsafeMutableBufferPointer { symPtr in
                                        emittedOut.withUnsafeMutableBufferPointer { emitPtr in
                                            var prefix = Int(pxPtr[0])
                                            emitPtr[0] = pxPtr[0]
                                            let count = pxPtr.count

                                            for i in 1..<count {
                                                let k = Int(pxPtr[i])
                                                let key = Int32((prefix << 8) | k)
                                                var slot = Int((UInt32(bitPattern: key) &* 2654435761) >> 19) & 8191

                                                var found = -1
                                                while true {
                                                    let existing = keyPtr[slot]
                                                    if existing == key {
                                                        found = Int(valPtr[slot])
                                                        break
                                                    } else if existing == -1 {
                                                        break
                                                    }
                                                    slot = (slot &+ 1) & 8191
                                                }

                                                if found != -1 {
                                                    prefix = found
                                                    emitPtr[i] = UInt8(k)
                                                    continue
                                                }

                                                if lossyMaxDistSq > 0 && k < centerCount {
                                                    var approxChild = -1
                                                    var bestDist = lossyMaxDistSq + 1
                                                    let distRow = k &* centerCount
                                                    var child = Int(headPtr[prefix])
                                                    while child != -1 {
                                                        let cs = Int(symPtr[child])
                                                        if cs < centerCount {
                                                            let d = distPtr[distRow &+ cs]
                                                            if d < bestDist {
                                                                bestDist = d
                                                                approxChild = child
                                                                if d == 0 { break }
                                                            }
                                                        }
                                                        child = Int(nextPtr[child])
                                                    }
                                                    if approxChild != -1 {
                                                        prefix = approxChild
                                                        emitPtr[i] = symPtr[approxChild]
                                                        continue
                                                    }
                                                }

                                                emitCode(prefix, size: codeSize)
                                                if nextCode < 4096 {
                                                    keyPtr[slot] = key
                                                    valPtr[slot] = Int16(nextCode)
                                                    nextPtr[nextCode] = headPtr[prefix]
                                                    headPtr[prefix] = Int16(nextCode)
                                                    symPtr[nextCode] = UInt8(k)
                                                    nextCode += 1
                                                    if nextCode > (1 << codeSize) && codeSize < 12 {
                                                        codeSize += 1
                                                    }
                                                } else {
                                                    emitCode(clearCode, size: codeSize)
                                                    keyPtr.update(repeating: -1)
                                                    headPtr.update(repeating: -1)
                                                    codeSize = minCodeSize + 1
                                                    nextCode = eoiCode + 1
                                                }
                                                prefix = k
                                                emitPtr[i] = UInt8(k)
                                            }

                                            emitCode(prefix, size: codeSize)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        emitCode(eoiCode, size: codeSize)
        if bitCount > 0 {
            blockLen += 1
            block[blockLen] = UInt8(bitBuffer & 0xFF)
            bitCount = 0
            bitBuffer = 0
        }
        flushBlock()
        out.append(0x00) // Sub-block terminator
        return out
    }
}
