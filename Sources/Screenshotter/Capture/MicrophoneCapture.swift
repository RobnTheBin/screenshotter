@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import ScreenshotterCore

public enum MicrophoneError: Error, LocalizedError {
    case permissionDenied
    case notFound
    case unavailable(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Recording with commentary needs Microphone access. Enable Screenshotter in System Settings → Privacy & Security → Microphone."
        case .notFound:
            return "No microphone was found. Connect one, or use Record Full Screen to record without commentary."
        case .unavailable(let reason):
            return "Could not start the microphone: \(reason)"
        }
    }
}

/// Delivers the default microphone's audio, timestamped on the host clock that screen frames also use.
final class MicrophoneCapture: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.screenshotter.recording.microphone")
    private let onSample: @Sendable (CMSampleBuffer, CMTime) -> Void

    /// Asks for microphone access if the user hasn't decided yet.
    static func ensureAvailable() async throws {
        guard AVCaptureDevice.default(for: .audio) != nil else { throw MicrophoneError.notFound }
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw MicrophoneError.permissionDenied }
    }

    init(sampleQueue: DispatchQueue, onSample: @escaping @Sendable (CMSampleBuffer, CMTime) -> Void) throws {
        self.onSample = onSample
        super.init()

        guard let device = AVCaptureDevice.default(for: .audio) else { throw MicrophoneError.notFound }
        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: device)
        } catch {
            throw MicrophoneError.unavailable(error.localizedDescription)
        }
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: AudioTimelineMixer.sampleRate,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        output.setSampleBufferDelegate(self, queue: sampleQueue)
        guard session.canAddInput(input), session.canAddOutput(output) else {
            throw MicrophoneError.unavailable("\(device.localizedName) can't be used.")
        }
        session.addInput(input)
        session.addOutput(output)
    }

    func start() async throws {
        // Starting and stopping block until the hardware responds, so keep them off the main thread.
        let isRunning = await withCheckedContinuation { continuation in
            sessionQueue.async { [session] in
                session.startRunning()
                continuation.resume(returning: session.isRunning)
            }
        }
        guard isRunning else { throw MicrophoneError.unavailable("The device didn't respond.") }
    }

    func stop() async {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [session] in
                session.stopRunning()
                continuation.resume()
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        var time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if let clock = session.synchronizationClock {
            time = CMSyncConvertTime(time, from: clock, to: CMClockGetHostTimeClock())
        }
        onSample(sampleBuffer, time)
    }
}
