import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public enum StorageError: Error, LocalizedError {
    case failedToCreateDirectory(URL, Error)
    case failedToEncodePNG(URL)
    case failedToWriteFile(URL, Error)

    public var errorDescription: String? {
        switch self {
        case .failedToCreateDirectory(let url, let error):
            return "Could not create capture folder at \(url.path): \(error.localizedDescription)"
        case .failedToEncodePNG(let url):
            return "Could not encode PNG image for \(url.lastPathComponent)"
        case .failedToWriteFile(let url, let error):
            return "Could not write capture file at \(url.path): \(error.localizedDescription)"
        }
    }
}

public struct CaptureStorageManager: Sendable {
    public init() {}

    public func monthFolderURL(
        baseFolder: URL,
        date: Date = Date(),
        format: MonthFolderFormat = .yearDashMonth
    ) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current

        switch format {
        case .yearDashMonth:
            formatter.dateFormat = "yyyy-MM"
            return baseFolder.appendingPathComponent(formatter.string(from: date), isDirectory: true)
        case .yearSlashMonth:
            let yearFmt = DateFormatter()
            yearFmt.locale = Locale(identifier: "en_US_POSIX")
            yearFmt.dateFormat = "yyyy"
            let monthFmt = DateFormatter()
            monthFmt.locale = Locale(identifier: "en_US_POSIX")
            monthFmt.dateFormat = "MM"
            return baseFolder
                .appendingPathComponent(yearFmt.string(from: date), isDirectory: true)
                .appendingPathComponent(monthFmt.string(from: date), isDirectory: true)
        case .yearMonthName:
            formatter.dateFormat = "yyyy-MM (MMMM)"
            return baseFolder.appendingPathComponent(formatter.string(from: date), isDirectory: true)
        }
    }

    public func prepareOutputURL(
        baseFolder: URL,
        kind: CaptureKind,
        date: Date = Date(),
        format: MonthFolderFormat = .yearDashMonth,
        fileExtensionOverride: String? = nil
    ) throws -> URL {
        let directory = monthFolderURL(baseFolder: baseFolder, date: date, format: format)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw StorageError.failedToCreateDirectory(directory, error)
        }

        let tsFormatter = DateFormatter()
        tsFormatter.locale = Locale(identifier: "en_US_POSIX")
        tsFormatter.timeZone = TimeZone.current
        tsFormatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let timestamp = tsFormatter.string(from: date)

        let baseName = "\(kind.filenamePrefix)_\(timestamp)"
        let ext = fileExtensionOverride ?? kind.fileExtension

        var candidate = directory.appendingPathComponent("\(baseName).\(ext)")
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(baseName)_\(suffix).\(ext)")
            suffix += 1
        }
        return candidate
    }

    public func savePNG(
        image: CGImage,
        baseFolder: URL,
        date: Date = Date(),
        format: MonthFolderFormat = .yearDashMonth
    ) throws -> CaptureItem {
        let outputURL = try prepareOutputURL(
            baseFolder: baseFolder,
            kind: .screenshot,
            date: date,
            format: format
        )
        guard let destination = CGImageDestinationCreateWithURL(
            outputURL as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw StorageError.failedToEncodePNG(outputURL)
        }

        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw StorageError.failedToEncodePNG(outputURL)
        }

        let fileSize = fileSizeBytes(at: outputURL)
        return CaptureItem(
            fileURL: outputURL,
            kind: .screenshot,
            createdAt: date,
            pixelWidth: image.width,
            pixelHeight: image.height,
            durationSeconds: nil,
            fileSizeBytes: fileSize
        )
    }

    public func fileSizeBytes(at url: URL) -> Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    }

    public func ensureBaseFolderExists(at url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
}
