import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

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

    /// Writes an animated GIF to `outputURL` with infinite looping and per-frame timing.
    public func encode(frames: [GifFrame], to outputURL: URL, loopCount: Int = 0) throws {
        guard !frames.isEmpty else {
            throw GifEncoderError.noFrames
        }

        guard let destination = CGImageDestinationCreateWithURL(
            outputURL as CFURL,
            UTType.gif.identifier as CFString,
            frames.count,
            nil
        ) else {
            throw GifEncoderError.failedToCreateDestination(outputURL)
        }

        let fileProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: loopCount
            ]
        ]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)

        for frame in frames {
            let clampedDelay = max(0.02, min(5.0, frame.delaySeconds))
            let frameProperties: [CFString: Any] = [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFDelayTime: clampedDelay,
                    kCGImagePropertyGIFUnclampedDelayTime: clampedDelay
                ]
            ]
            CGImageDestinationAddImage(destination, frame.image, frameProperties as CFDictionary)
        }

        guard CGImageDestinationFinalize(destination) else {
            throw GifEncoderError.failedToFinalize(outputURL)
        }
    }
}
