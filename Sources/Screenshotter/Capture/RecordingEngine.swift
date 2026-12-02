import AppKit
@preconcurrency import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
@preconcurrency import ScreenCaptureKit
import ScreenshotterCore

public enum RecordingMode: String, Sendable {
    case gif
    case video

    public var captureKind: CaptureKind {
        switch self {
        case .gif: return .gif
        case .video: return .video
        }
    }

    public var displayName: String {
        switch self {
        case .gif: return "GIF"
        case .video: return "Video"
        }
    }
}

public enum RecordingState: Equatable, Sendable {
    case idle
    case recording(RecordingMode)
    case paused(RecordingMode)
    case finalizing(RecordingMode)
}

public enum RecordingError: Error, LocalizedError {
    case alreadyRecording
    case invalidSelection
    case writerSetupFailed(String)
    case noFramesCaptured
    case encodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .alreadyRecording:
            return "A recording is already in progress."
        case .invalidSelection:
            return "Please select a valid region before recording."
        case .writerSetupFailed(let reason):
            return "Could not initialize video writer: \(reason)"
        case .noFramesCaptured:
            return "No frames were captured during the recording."
        case .encodingFailed(let reason):
            return "Failed to finalize recording: \(reason)"
        }
    }
}

/// Thread-safe frame sink for SCStream output buffers supporting pause/resume without timestamp gaps.
private final class StreamSampleProcessor: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let mode: RecordingMode
    let targetPixelWidth: Int
    let targetPixelHeight: Int
    let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    var onStreamError: (@Sendable (Error) -> Void)?

    private let lock = NSLock()
    private var isPaused: Bool = false
    private var isCancelled: Bool = false
    private var isFinalizing: Bool = false

    // Video writer state (protected by `lock`)
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var writerStarted: Bool = false
    private var lastWrittenPTS: CMTime?
    private var pauseStartPTS: CMTime?
    private var totalPausedDuration: CMTime = .zero
    private var videoFrameCount: Int = 0

    // GIF buffer state (protected by `lock`)
    private var gifFrames: [GifFrame] = []
    private var lastGifFrameTime: CFTimeInterval?
    private let gifTargetFrameInterval: Double
    private let gifMaxWidth: Int

    init(
        mode: RecordingMode,
        targetPixelWidth: Int,
        targetPixelHeight: Int,
        gifFPS: Int,
        gifMaxWidth: Int,
        assetWriter: AVAssetWriter? = nil,
        videoInput: AVAssetWriterInput? = nil
    ) {
        self.mode = mode
        self.targetPixelWidth = targetPixelWidth
        self.targetPixelHeight = targetPixelHeight
        self.assetWriter = assetWriter
        self.videoInput = videoInput
        self.gifTargetFrameInterval = 1.0 / Double(max(1, gifFPS))
        self.gifMaxWidth = gifMaxWidth
        super.init()
    }

    func setPaused(_ paused: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard isPaused != paused else { return }
        isPaused = paused
        lastGifFrameTime = nil
    }

    func beginFinalizing() {
        lock.lock()
        isFinalizing = true
        lock.unlock()
    }

    func cancelAndCleanup() {
        lock.lock()
        isCancelled = true
        gifFrames.removeAll()
        let writer = assetWriter
        assetWriter = nil
        videoInput = nil
        lock.unlock()
        writer?.cancelWriting()
    }

    func drainGifFrames() -> [GifFrame] {
        lock.lock()
        defer { lock.unlock() }
        let captured = gifFrames
        gifFrames.removeAll()
        return captured
    }

    func finishVideoWriting() async throws {
        let writerAndInput: (AVAssetWriter, AVAssetWriterInput)? = {
            lock.lock()
            defer { lock.unlock() }
            guard let writer = assetWriter, let input = videoInput, writerStarted, videoFrameCount > 0 else {
                return nil
            }
            return (writer, input)
        }()

        guard let (writer, input) = writerAndInput else {
            throw RecordingError.noFramesCaptured
        }

        input.markAsFinished()
        await withCheckedContinuation { continuation in
            writer.finishWriting {
                continuation.resume()
            }
        }

        if writer.status == .failed {
            let message = writer.error?.localizedDescription ?? "Unknown writer failure"
            throw RecordingError.encodingFailed(message)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStreamError?(error)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        guard CMSampleBufferIsValid(sampleBuffer) else { return }

        // Check frame status from ScreenCaptureKit attachments so blank/suspended frames are ignored.
        if let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let attachments = attachmentsArray.first,
           let statusRaw = attachments[.status] as? Int,
           let status = SCFrameStatus(rawValue: statusRaw),
           status != .complete && status != .idle {
            return
        }

        switch mode {
        case .video:
            handleVideoSample(sampleBuffer)
        case .gif:
            handleGifSample(sampleBuffer)
        }
    }

    private func handleVideoSample(_ sampleBuffer: CMSampleBuffer) {
        let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard rawPTS.isValid else { return }

        lock.lock()
        guard !isCancelled, !isFinalizing else {
            lock.unlock()
            return
        }

        if isPaused {
            if pauseStartPTS == nil {
                pauseStartPTS = rawPTS
            }
            lock.unlock()
            return
        }

        if let pauseStart = pauseStartPTS {
            let delta = CMTimeSubtract(rawPTS, pauseStart)
            if delta.isValid && CMTimeCompare(delta, .zero) > 0 {
                totalPausedDuration = CMTimeAdd(totalPausedDuration, delta)
            }
            pauseStartPTS = nil
        }

        var adjustedPTS = CMTimeSubtract(rawPTS, totalPausedDuration)
        if let last = lastWrittenPTS, CMTimeCompare(adjustedPTS, last) <= 0 {
            adjustedPTS = CMTimeAdd(last, CMTime(value: 1, timescale: 600))
        }

        guard let writer = assetWriter, let input = videoInput else {
            lock.unlock()
            return
        }

        let needsStartSession = !writerStarted
        if needsStartSession {
            writerStarted = true
        }
        lock.unlock()

        if needsStartSession && writer.status == .unknown {
            writer.startWriting()
            writer.startSession(atSourceTime: adjustedPTS)
        }

        guard writer.status == .writing, input.isReadyForMoreMediaData else { return }

        let bufferToAppend: CMSampleBuffer
        if CMTimeCompare(adjustedPTS, rawPTS) != 0 {
            var timing = CMSampleTimingInfo(
                duration: CMSampleBufferGetDuration(sampleBuffer),
                presentationTimeStamp: adjustedPTS,
                decodeTimeStamp: .invalid
            )
            var retimed: CMSampleBuffer?
            let status = CMSampleBufferCreateCopyWithNewTiming(
                allocator: kCFAllocatorDefault,
                sampleBuffer: sampleBuffer,
                sampleTimingEntryCount: 1,
                sampleTimingArray: &timing,
                sampleBufferOut: &retimed
            )
            guard status == noErr, let retimed else { return }
            bufferToAppend = retimed
        } else {
            bufferToAppend = sampleBuffer
        }

        if input.append(bufferToAppend) {
            lock.lock()
            lastWrittenPTS = adjustedPTS
            videoFrameCount += 1
            lock.unlock()
        }
    }

    private func handleGifSample(_ sampleBuffer: CMSampleBuffer) {
        let now = CACurrentMediaTime()

        lock.lock()
        guard !isCancelled, !isFinalizing, !isPaused else {
            lock.unlock()
            return
        }

        let delayForFrame: Double
        if let last = lastGifFrameTime {
            let elapsed = now - last
            if elapsed < gifTargetFrameInterval * 0.85 {
                lock.unlock()
                return
            }
            delayForFrame = min(1.0, max(gifTargetFrameInterval, elapsed))
        } else {
            delayForFrame = gifTargetFrameInterval
        }
        lastGifFrameTime = now
        lock.unlock()

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = ciImage.extent
        guard extent.width >= 1, extent.height >= 1,
              let cgImage = ciContext.createCGImage(ciImage, from: extent) else {
            return
        }

        let scaled = GifEncoder.scaledImage(cgImage, maxWidth: gifMaxWidth)
        let frame = GifFrame(image: scaled, delaySeconds: delayForFrame)

        lock.lock()
        if !isCancelled && !isFinalizing && gifFrames.count < 1800 {
            gifFrames.append(frame)
        }
        lock.unlock()
    }
}

@MainActor
public final class RecordingEngine: ObservableObject {
    @Published public private(set) var state: RecordingState = .idle
    @Published public private(set) var elapsedSeconds: Double = 0

    private let captureService: ScreenCaptureService
    private let storageManager: CaptureStorageManager
    private let sampleQueue = DispatchQueue(label: "com.screenshotter.recording.samples", qos: .userInitiated)

    private var stream: SCStream?
    private var processor: StreamSampleProcessor?
    private var outputURL: URL?
    private var activeMode: RecordingMode?
    private var targetWidthPx: Int = 0
    private var targetHeightPx: Int = 0

    private var timer: Timer?
    private var activeRunStartDate: Date?
    private var accumulatedActiveSeconds: Double = 0

    public init(
        captureService: ScreenCaptureService,
        storageManager: CaptureStorageManager = CaptureStorageManager()
    ) {
        self.captureService = captureService
        self.storageManager = storageManager
    }

    public func startRecording(
        mode: RecordingMode,
        screen: NSScreen,
        selectionRect: CGRect,
        settings: AppSettingsData
    ) async throws {
        guard state == .idle else {
            throw RecordingError.alreadyRecording
        }
        guard selectionRect.width >= 8, selectionRect.height >= 8 else {
            throw RecordingError.invalidSelection
        }

        let (_, filter) = try await captureService.makeContentFilter(for: screen)
        let scale = screen.backingScaleFactor

        let rawWidthPx = max(2, Int((selectionRect.width * scale).rounded()))
        let rawHeightPx = max(2, Int((selectionRect.height * scale).rounded()))
        // H.264 requires even dimensions.
        let evenWidthPx = max(2, (rawWidthPx / 2) * 2)
        let evenHeightPx = max(2, (rawHeightPx / 2) * 2)

        let baseFolder = URL(
            fileURLWithPath: (settings.saveFolderPath as NSString).expandingTildeInPath,
            isDirectory: true
        )
        let destinationURL = try storageManager.prepareOutputURL(
            baseFolder: baseFolder,
            kind: mode.captureKind,
            date: Date(),
            format: settings.monthFolderFormat
        )

        let streamConfig = SCStreamConfiguration()
        streamConfig.sourceRect = selectionRect
        streamConfig.showsCursor = settings.showCursorInRecordings
        streamConfig.capturesAudio = false
        streamConfig.scalesToFit = true
        streamConfig.pixelFormat = kCVPixelFormatType_32BGRA
        streamConfig.queueDepth = 5

        let processor: StreamSampleProcessor

        switch mode {
        case .video:
            streamConfig.width = evenWidthPx
            streamConfig.height = evenHeightPx
            let fps = max(15, settings.videoFPS)
            streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))

            let writer: AVAssetWriter
            do {
                writer = try AVAssetWriter(outputURL: destinationURL, fileType: .mp4)
            } catch {
                throw RecordingError.writerSetupFailed(error.localizedDescription)
            }

            let pixelCount = Double(evenWidthPx * evenHeightPx)
            let bitrate = max(1_200_000, Int(pixelCount * Double(fps) * settings.videoQuality.bitsPerPixelFactor))
            let videoSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: evenWidthPx,
                AVVideoHeightKey: evenHeightPx,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: bitrate,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                    AVVideoExpectedSourceFrameRateKey: fps
                ]
            ]

            let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else {
                throw RecordingError.writerSetupFailed("Cannot attach H.264 video input.")
            }
            writer.add(input)

            processor = StreamSampleProcessor(
                mode: .video,
                targetPixelWidth: evenWidthPx,
                targetPixelHeight: evenHeightPx,
                gifFPS: settings.gifFPS,
                gifMaxWidth: settings.gifMaxWidth,
                assetWriter: writer,
                videoInput: input
            )

        case .gif:
            let gifWidth: Int
            let gifHeight: Int
            if settings.gifMaxWidth > 0 && rawWidthPx > settings.gifMaxWidth {
                let ratio = Double(settings.gifMaxWidth) / Double(rawWidthPx)
                gifWidth = settings.gifMaxWidth
                gifHeight = max(2, Int((Double(rawHeightPx) * ratio).rounded()))
            } else {
                gifWidth = rawWidthPx
                gifHeight = rawHeightPx
            }
            streamConfig.width = gifWidth
            streamConfig.height = gifHeight
            let fps = max(5, settings.gifFPS)
            streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))

            processor = StreamSampleProcessor(
                mode: .gif,
                targetPixelWidth: gifWidth,
                targetPixelHeight: gifHeight,
                gifFPS: fps,
                gifMaxWidth: settings.gifMaxWidth
            )
        }

        let scStream = SCStream(filter: filter, configuration: streamConfig, delegate: processor)
        try scStream.addStreamOutput(processor, type: .screen, sampleHandlerQueue: sampleQueue)
        try await scStream.startCapture()

        self.stream = scStream
        self.processor = processor
        self.outputURL = destinationURL
        self.activeMode = mode
        self.targetWidthPx = processor.targetPixelWidth
        self.targetHeightPx = processor.targetPixelHeight
        self.accumulatedActiveSeconds = 0
        self.activeRunStartDate = Date()
        self.elapsedSeconds = 0
        self.state = .recording(mode)

        startElapsedTimer()
    }

    public func togglePause() {
        switch state {
        case .recording(let mode):
            if let start = activeRunStartDate {
                accumulatedActiveSeconds += Date().timeIntervalSince(start)
                activeRunStartDate = nil
            }
            elapsedSeconds = accumulatedActiveSeconds
            processor?.setPaused(true)
            state = .paused(mode)
        case .paused(let mode):
            activeRunStartDate = Date()
            processor?.setPaused(false)
            state = .recording(mode)
        default:
            break
        }
    }

    public func finalizeRecording() async throws -> CaptureItem {
        guard let mode = activeMode, let outputURL, let processor else {
            throw RecordingError.noFramesCaptured
        }

        if let start = activeRunStartDate {
            accumulatedActiveSeconds += Date().timeIntervalSince(start)
            activeRunStartDate = nil
        }
        let finalDuration = max(0.1, accumulatedActiveSeconds)
        elapsedSeconds = finalDuration
        stopElapsedTimer()
        state = .finalizing(mode)

        processor.beginFinalizing()

        if let stream {
            try? await stream.stopCapture()
        }
        self.stream = nil

        defer {
            cleanupSession()
        }

        switch mode {
        case .video:
            do {
                try await processor.finishVideoWriting()
            } catch {
                try? FileManager.default.removeItem(at: outputURL)
                throw error
            }

            let fileSize = storageManager.fileSizeBytes(at: outputURL)
            return CaptureItem(
                fileURL: outputURL,
                kind: .video,
                createdAt: Date(),
                pixelWidth: targetWidthPx,
                pixelHeight: targetHeightPx,
                durationSeconds: finalDuration,
                fileSizeBytes: fileSize
            )

        case .gif:
            let frames = processor.drainGifFrames()
            guard !frames.isEmpty else {
                throw RecordingError.noFramesCaptured
            }

            let encodedWidth = frames.first?.image.width ?? targetWidthPx
            let encodedHeight = frames.first?.image.height ?? targetHeightPx

            try await Task.detached(priority: .userInitiated) {
                let encoder = GifEncoder()
                try encoder.encode(frames: frames, to: outputURL, loopCount: 0)
            }.value

            let fileSize = storageManager.fileSizeBytes(at: outputURL)
            return CaptureItem(
                fileURL: outputURL,
                kind: .gif,
                createdAt: Date(),
                pixelWidth: encodedWidth,
                pixelHeight: encodedHeight,
                durationSeconds: finalDuration,
                fileSizeBytes: fileSize
            )
        }
    }

    public func cancelRecording() async {
        stopElapsedTimer()

        if let stream {
            try? await stream.stopCapture()
        }
        self.stream = nil

        processor?.cancelAndCleanup()

        if let outputURL {
            try? FileManager.default.removeItem(at: outputURL)
        }

        cleanupSession()
    }

    private func cleanupSession() {
        processor = nil
        outputURL = nil
        activeMode = nil
        activeRunStartDate = nil
        accumulatedActiveSeconds = 0
        elapsedSeconds = 0
        state = .idle
    }

    private func startElapsedTimer() {
        stopElapsedTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let start = self.activeRunStartDate {
                    self.elapsedSeconds = self.accumulatedActiveSeconds + Date().timeIntervalSince(start)
                }
            }
        }
    }

    private func stopElapsedTimer() {
        timer?.invalidate()
        timer = nil
    }
}
