import AppKit
@preconcurrency import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
@preconcurrency import ScreenCaptureKit
import ScreenshotterCore
import VideoToolbox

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
fileprivate final class StreamSampleProcessor: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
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
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private let audioTrack: CommentaryAudioTrack?
    private var writerStarted: Bool = false
    private var sessionStartPTS: CMTime?
    private var lastWrittenPTS: CMTime?
    private var pauseStartPTS: CMTime?
    private var totalPausedDuration: CMTime = .zero
    private var videoFrameCount: Int = 0
    private var writerFailureDescription: String?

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
        videoInput: AVAssetWriterInput? = nil,
        pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor? = nil,
        audioTrack: CommentaryAudioTrack? = nil
    ) {
        self.mode = mode
        self.targetPixelWidth = targetPixelWidth
        self.targetPixelHeight = targetPixelHeight
        self.assetWriter = assetWriter
        self.videoInput = videoInput
        self.pixelBufferAdaptor = pixelBufferAdaptor
        self.audioTrack = audioTrack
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
        pixelBufferAdaptor = nil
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

    func finishVideoWriting(finalDuration: Double) async throws {
        let snapshot: (
            writer: AVAssetWriter?,
            input: AVAssetWriterInput?,
            started: Bool,
            frameCount: Int,
            lastPTS: CMTime?,
            failureDesc: String?
        ) = {
            lock.lock()
            defer { lock.unlock() }
            return (assetWriter, videoInput, writerStarted, videoFrameCount, lastWrittenPTS, writerFailureDescription)
        }()

        guard let writer = snapshot.writer, let input = snapshot.input else {
            throw RecordingError.noFramesCaptured
        }

        if writer.status == .failed {
            let message = snapshot.failureDesc ?? writer.error?.localizedDescription ?? "Unknown writer failure"
            throw RecordingError.encodingFailed(message)
        }

        guard snapshot.started, snapshot.frameCount > 0 else {
            if writer.status == .writing {
                writer.cancelWriting()
            }
            throw RecordingError.noFramesCaptured
        }

        if writer.status == .writing {
            input.markAsFinished()
            await audioTrack?.finish()
            if let lastPTS = snapshot.lastPTS {
                let minEnd = CMTimeAdd(lastPTS, CMTime(value: 1, timescale: 30))
                let targetEnd = CMTime(seconds: max(0.1, finalDuration), preferredTimescale: 600)
                let endPTS = CMTimeMaximum(minEnd, targetEnd)
                writer.endSession(atSourceTime: endPTS)
            }
            await withCheckedContinuation { continuation in
                writer.finishWriting {
                    continuation.resume()
                }
            }
        }

        if writer.status != .completed {
            let message = snapshot.failureDesc
                ?? writer.error?.localizedDescription
                ?? "Writer finished with status \(writer.status.rawValue)"
            throw RecordingError.encodingFailed(message)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStreamError?(error)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio {
            handleAudioSample(sampleBuffer, from: .system, at: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
            return
        }
        guard type == .screen else { return }
        guard CMSampleBufferIsValid(sampleBuffer), CMSampleBufferDataIsReady(sampleBuffer) else { return }

        // Only process complete frames carrying an actual image buffer; .idle/.blank/.suspended frames lack pixel data.
        guard let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let attachments = attachmentsArray.first,
              let statusRaw = attachments[.status] as? Int,
              let status = SCFrameStatus(rawValue: statusRaw),
              status == .complete else {
            return
        }
        guard CMSampleBufferGetImageBuffer(sampleBuffer) != nil else { return }

        switch mode {
        case .video:
            handleVideoSample(sampleBuffer)
        case .gif:
            handleGifSample(sampleBuffer)
        }
    }

    /// Must be called on the sample queue. `hostTime` is on the same clock as the screen frames.
    func handleAudioSample(_ sampleBuffer: CMSampleBuffer, from source: CommentaryAudioTrack.Source, at hostTime: CMTime) {
        guard let audioTrack, hostTime.isNumeric, CMSampleBufferDataIsReady(sampleBuffer) else { return }

        lock.lock()
        // The first video frame starts the timeline, and the first one after a pause resumes it.
        // Audio still arriving while finalizing is kept: it was heard before the recording ended.
        guard !isCancelled, !isPaused, pauseStartPTS == nil,
              let start = sessionStartPTS, let writer = assetWriter else {
            lock.unlock()
            return
        }
        let time = CMTimeSubtract(CMTimeSubtract(hostTime, start), totalPausedDuration)
        lock.unlock()

        guard writer.status == .writing else { return }
        audioTrack.append(sampleBuffer, from: source, at: time)
    }

    private func handleVideoSample(_ sampleBuffer: CMSampleBuffer) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard rawPTS.isValid && rawPTS.isNumeric else { return }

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

        if sessionStartPTS == nil {
            sessionStartPTS = rawPTS
        }
        let startPTS = sessionStartPTS ?? rawPTS
        var adjustedPTS = CMTimeSubtract(CMTimeSubtract(rawPTS, startPTS), totalPausedDuration)
        if CMTimeCompare(adjustedPTS, .zero) < 0 {
            adjustedPTS = .zero
        }
        if let last = lastWrittenPTS, CMTimeCompare(adjustedPTS, last) <= 0 {
            adjustedPTS = CMTimeAdd(last, CMTime(value: 1, timescale: 600))
        }

        guard let writer = assetWriter, let input = videoInput, let adaptor = pixelBufferAdaptor else {
            lock.unlock()
            return
        }

        let needsStartSession = !writerStarted
        if needsStartSession {
            writerStarted = true
        }
        lock.unlock()

        if needsStartSession && writer.status == .unknown {
            guard writer.startWriting() else {
                lock.lock()
                writerFailureDescription = writer.error?.localizedDescription ?? "AVAssetWriter failed to start writing."
                lock.unlock()
                return
            }
            writer.startSession(atSourceTime: adjustedPTS)
        }

        if writer.status == .failed {
            lock.lock()
            writerFailureDescription = writer.error?.localizedDescription ?? writerFailureDescription
            lock.unlock()
            return
        }

        guard writer.status == .writing, input.isReadyForMoreMediaData else { return }

        let pbWidth = CVPixelBufferGetWidth(pixelBuffer)
        let pbHeight = CVPixelBufferGetHeight(pixelBuffer)
        let pbFormat = CVPixelBufferGetPixelFormatType(pixelBuffer)
        let bufferToAppend: CVPixelBuffer
        if pbWidth == targetPixelWidth && pbHeight == targetPixelHeight && pbFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange {
            bufferToAppend = pixelBuffer
        } else if let converted = makePoolPixelBuffer(from: pixelBuffer, adaptor: adaptor) {
            bufferToAppend = converted
        } else {
            return
        }

        if adaptor.append(bufferToAppend, withPresentationTime: adjustedPTS) {
            lock.lock()
            lastWrittenPTS = adjustedPTS
            videoFrameCount += 1
            lock.unlock()
        } else if writer.status == .failed {
            lock.lock()
            writerFailureDescription = writer.error?.localizedDescription ?? "Failed to append video frame."
            lock.unlock()
        }
    }

    private func makePoolPixelBuffer(
        from sourceBuffer: CVPixelBuffer,
        adaptor: AVAssetWriterInputPixelBufferAdaptor
    ) -> CVPixelBuffer? {
        guard let pool = adaptor.pixelBufferPool else { return nil }
        var outputBuffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &outputBuffer)
        guard status == kCVReturnSuccess, let dst = outputBuffer else { return nil }

        let ciSource = CIImage(cvPixelBuffer: sourceBuffer)
        let srcExtent = ciSource.extent
        guard srcExtent.width > 0, srcExtent.height > 0 else { return nil }

        let sx = CGFloat(targetPixelWidth) / srcExtent.width
        let sy = CGFloat(targetPixelHeight) / srcExtent.height
        let scaled = ciSource.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        let bounds = CGRect(x: 0, y: 0, width: targetPixelWidth, height: targetPixelHeight)
        ciContext.render(scaled, to: dst, bounds: bounds, colorSpace: CGColorSpaceCreateDeviceRGB())
        return dst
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

public final class PendingRecordingExport: @unchecked Sendable {
    private let mode: RecordingMode
    private let outputURL: URL
    private let stream: SCStream?
    private let microphone: MicrophoneCapture?
    private let sampleQueue: DispatchQueue
    private let processor: StreamSampleProcessor
    private let finalDuration: Double
    private let targetWidthPx: Int
    private let targetHeightPx: Int
    private let gifQuality: GifQuality
    private let animatedFormat: AnimatedFormat
    private let storageManager: CaptureStorageManager

    fileprivate init(
        mode: RecordingMode,
        outputURL: URL,
        stream: SCStream?,
        microphone: MicrophoneCapture?,
        sampleQueue: DispatchQueue,
        processor: StreamSampleProcessor,
        finalDuration: Double,
        targetWidthPx: Int,
        targetHeightPx: Int,
        gifQuality: GifQuality,
        animatedFormat: AnimatedFormat,
        storageManager: CaptureStorageManager
    ) {
        self.mode = mode
        self.outputURL = outputURL
        self.stream = stream
        self.microphone = microphone
        self.sampleQueue = sampleQueue
        self.processor = processor
        self.finalDuration = finalDuration
        self.targetWidthPx = targetWidthPx
        self.targetHeightPx = targetHeightPx
        self.gifQuality = gifQuality
        self.animatedFormat = animatedFormat
        self.storageManager = storageManager
    }

    public func finish() async throws -> CaptureItem {
        if let stream {
            try? await stream.stopCapture()
        }
        await microphone?.stop()

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sampleQueue.async {
                continuation.resume()
            }
        }

        switch mode {
        case .video:
            do {
                try await processor.finishVideoWriting(finalDuration: finalDuration)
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
            let encoder = GifEncoder()
            if animatedFormat == .heics {
                try encoder.encodeAnimatedHEIC(frames: frames, to: outputURL, loopCount: 0, quality: gifQuality)
            } else {
                try encoder.encode(frames: frames, to: outputURL, loopCount: 0, quality: gifQuality)
            }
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
}

@MainActor
public final class RecordingEngine: ObservableObject {
    @Published public private(set) var state: RecordingState = .idle
    @Published public private(set) var elapsedSeconds: Double = 0

    private let captureService: ScreenCaptureService
    private let storageManager: CaptureStorageManager
    private var activeSampleQueue: DispatchQueue?
    private var activeGifQuality: GifQuality = .balanced
    private var activeAnimatedFormat: AnimatedFormat = .gif

    private var stream: SCStream?
    private var microphone: MicrophoneCapture?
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

    /// `withCommentary` adds a sound track with system audio and the microphone; it only applies to videos.
    public func startRecording(
        mode: RecordingMode,
        screen: NSScreen,
        selectionRect: CGRect,
        withCommentary: Bool = false,
        settings: AppSettingsData
    ) async throws {
        guard state == .idle else {
            throw RecordingError.alreadyRecording
        }
        let screenBounds = CGRect(origin: .zero, size: screen.frame.size)
        let clampedRect = selectionRect.intersection(screenBounds)
        guard clampedRect.width >= 8, clampedRect.height >= 8 else {
            throw RecordingError.invalidSelection
        }

        let (_, filter) = try await captureService.makeContentFilter(for: screen)
        let scale = screen.backingScaleFactor

        let rawWidthPx = max(2, Int((clampedRect.width * scale).rounded()))
        let rawHeightPx = max(2, Int((clampedRect.height * scale).rounded()))

        let baseFolder = URL(
            fileURLWithPath: (settings.saveFolderPath as NSString).expandingTildeInPath,
            isDirectory: true
        )
        let destinationURL = try storageManager.prepareOutputURL(
            baseFolder: baseFolder,
            kind: mode.captureKind,
            date: Date(),
            format: settings.monthFolderFormat,
            fileExtensionOverride: mode == .gif ? settings.animatedFormat.fileExtension : nil
        )

        let streamConfig = SCStreamConfiguration()
        streamConfig.sourceRect = clampedRect
        streamConfig.showsCursor = settings.showCursorInRecordings
        let recordsAudio = withCommentary && mode == .video
        streamConfig.capturesAudio = recordsAudio
        if recordsAudio {
            streamConfig.sampleRate = AudioTimelineMixer.sampleRate
            streamConfig.channelCount = AudioTimelineMixer.channelCount
            streamConfig.excludesCurrentProcessAudio = true
        }
        streamConfig.scalesToFit = true
        streamConfig.queueDepth = 5

        let processor: StreamSampleProcessor
        let sampleQueue = DispatchQueue(
            label: "com.screenshotter.recording.samples.\(UUID().uuidString)",
            qos: .userInitiated
        )

        switch mode {
        case .video:
            streamConfig.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            // Hardware video encoders require even dimensions within encoder bounds.
            let effectiveVideoScale = min(scale, settings.videoScale.maxScaleFactor)
            let videoRawWidthPx = max(2, Int((clampedRect.width * effectiveVideoScale).rounded()))
            let videoRawHeightPx = max(2, Int((clampedRect.height * effectiveVideoScale).rounded()))
            let maxDim = settings.videoQuality.maxDimension
            var scaledW = Double(videoRawWidthPx)
            var scaledH = Double(videoRawHeightPx)
            let longest = max(scaledW, scaledH)
            if longest > Double(maxDim) {
                let ratio = Double(maxDim) / longest
                scaledW *= ratio
                scaledH *= ratio
            }
            let evenWidthPx = min(maxDim, max(16, (Int(scaledW.rounded()) / 2) * 2))
            let evenHeightPx = min(maxDim, max(16, (Int(scaledH.rounded()) / 2) * 2))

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
            writer.shouldOptimizeForNetworkUse = true

            let videoSettings: [String: Any]
            switch settings.videoCodec {
            case .hevc:
                let compressionProps: [String: Any] = [
                    AVVideoQualityKey: settings.videoQuality.hevcQuality,
                    AVVideoExpectedSourceFrameRateKey: fps,
                    AVVideoMaxKeyFrameIntervalKey: fps * 10,
                    AVVideoMaxKeyFrameIntervalDurationKey: 10.0,
                    AVVideoAllowFrameReorderingKey: true,
                    kVTCompressionPropertyKey_RealTime as String: false,
                    kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality as String: false
                ]
                videoSettings = [
                    AVVideoCodecKey: AVVideoCodecType.hevc,
                    AVVideoWidthKey: evenWidthPx,
                    AVVideoHeightKey: evenHeightPx,
                    AVVideoCompressionPropertiesKey: compressionProps
                ]
            case .h264:
                let bitrate = settings.videoQuality.h264TargetBitrate(width: evenWidthPx, height: evenHeightPx, fps: fps)
                let compressionProps: [String: Any] = [
                    AVVideoAverageBitRateKey: bitrate,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                    AVVideoH264EntropyModeKey: AVVideoH264EntropyModeCABAC,
                    AVVideoExpectedSourceFrameRateKey: fps,
                    AVVideoMaxKeyFrameIntervalKey: fps * 10,
                    AVVideoMaxKeyFrameIntervalDurationKey: 10.0,
                    AVVideoAllowFrameReorderingKey: true,
                    kVTCompressionPropertyKey_RealTime as String: false,
                    kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality as String: false
                ]
                videoSettings = [
                    AVVideoCodecKey: AVVideoCodecType.h264,
                    AVVideoWidthKey: evenWidthPx,
                    AVVideoHeightKey: evenHeightPx,
                    AVVideoCompressionPropertiesKey: compressionProps
                ]
            }

            let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else {
                throw RecordingError.writerSetupFailed("Cannot attach video input.")
            }
            writer.add(input)

            let audioTrack = recordsAudio ? CommentaryAudioTrack() : nil
            if let audioTrack {
                guard writer.canAdd(audioTrack.input) else {
                    throw RecordingError.writerSetupFailed("Cannot attach audio input.")
                }
                writer.add(audioTrack.input)
            }

            let sourcePixelAttributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferWidthKey as String: evenWidthPx,
                kCVPixelBufferHeightKey as String: evenHeightPx
            ]
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: sourcePixelAttributes
            )

            processor = StreamSampleProcessor(
                mode: .video,
                targetPixelWidth: evenWidthPx,
                targetPixelHeight: evenHeightPx,
                gifFPS: settings.gifFPS,
                gifMaxWidth: settings.gifMaxWidth,
                assetWriter: writer,
                videoInput: input,
                pixelBufferAdaptor: adaptor,
                audioTrack: audioTrack
            )

        case .gif:
            streamConfig.pixelFormat = kCVPixelFormatType_32BGRA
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

        var microphone: MicrophoneCapture?
        if recordsAudio {
            try scStream.addStreamOutput(processor, type: .audio, sampleHandlerQueue: sampleQueue)
            // Started first, so speech isn't missing from the beginning of the video.
            let capture = try MicrophoneCapture(sampleQueue: sampleQueue) { [processor] sampleBuffer, hostTime in
                processor.handleAudioSample(sampleBuffer, from: .microphone, at: hostTime)
            }
            try await capture.start()
            microphone = capture
        }
        do {
            try await scStream.startCapture()
        } catch {
            await microphone?.stop()
            throw error
        }

        self.stream = scStream
        self.microphone = microphone
        self.activeSampleQueue = sampleQueue
        self.activeGifQuality = settings.gifQuality
        self.activeAnimatedFormat = settings.animatedFormat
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

    public func detachForBackgroundFinalization() throws -> PendingRecordingExport {
        guard let mode = activeMode,
              let outputURL,
              let processor,
              let sampleQueue = activeSampleQueue else {
            throw RecordingError.noFramesCaptured
        }

        if let start = activeRunStartDate {
            accumulatedActiveSeconds += Date().timeIntervalSince(start)
            activeRunStartDate = nil
        }
        let finalDuration = max(0.1, accumulatedActiveSeconds)
        elapsedSeconds = finalDuration
        stopElapsedTimer()
        processor.beginFinalizing()

        let export = PendingRecordingExport(
            mode: mode,
            outputURL: outputURL,
            stream: stream,
            microphone: microphone,
            sampleQueue: sampleQueue,
            processor: processor,
            finalDuration: finalDuration,
            targetWidthPx: targetWidthPx,
            targetHeightPx: targetHeightPx,
            gifQuality: activeGifQuality,
            animatedFormat: activeAnimatedFormat,
            storageManager: storageManager
        )
        cleanupSession()
        return export
    }

    public func finalizeRecording() async throws -> CaptureItem {
        let export = try detachForBackgroundFinalization()
        return try await export.finish()
    }

    public func detachForBackgroundCancellation() -> (@Sendable () async -> Void)? {
        stopElapsedTimer()
        processor?.beginFinalizing()

        let streamToStop = stream
        let microphoneToStop = microphone
        let queueToDrain = activeSampleQueue
        let procToCancel = processor
        let urlToDelete = outputURL

        cleanupSession()

        guard streamToStop != nil || procToCancel != nil || urlToDelete != nil else {
            return nil
        }

        return { @Sendable in
            if let streamToStop {
                try? await streamToStop.stopCapture()
            }
            await microphoneToStop?.stop()
            if let queueToDrain {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    queueToDrain.async {
                        continuation.resume()
                    }
                }
            }
            procToCancel?.cancelAndCleanup()
            if let urlToDelete {
                try? FileManager.default.removeItem(at: urlToDelete)
            }
        }
    }

    public func cancelRecording() async {
        await detachForBackgroundCancellation()?()
    }

    private func cleanupSession() {
        stream = nil
        microphone = nil
        activeSampleQueue = nil
        activeGifQuality = .balanced
        activeAnimatedFormat = .gif
        targetWidthPx = 0
        targetHeightPx = 0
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
