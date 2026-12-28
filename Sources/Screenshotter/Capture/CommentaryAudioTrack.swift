@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import ScreenshotterCore

/// Writes system sound and the microphone as one mixed AAC track. A single track is used because
/// many players and websites only play the first one.
///
/// Not thread-safe: use it from the recording's sample queue, or after that queue has been drained.
final class CommentaryAudioTrack {
    enum Source: Int, CaseIterable {
        case system
        case microphone
    }

    let input: AVAssetWriterInput
    private var mixer = AudioTimelineMixer(sourceCount: Source.allCases.count)
    private var pending: [CMSampleBuffer] = []

    private static let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: Double(AudioTimelineMixer.sampleRate),
        channels: AVAudioChannelCount(AudioTimelineMixer.channelCount),
        interleaved: true
    )!

    init() {
        input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: AudioTimelineMixer.sampleRate,
            AVNumberOfChannelsKey: AudioTimelineMixer.channelCount,
            AVEncoderBitRateKey: 160_000
        ])
        input.expectsMediaDataInRealTime = true
    }

    /// Adds audio at `time` on the video's timeline. The writer's session must have started.
    func append(_ sampleBuffer: CMSampleBuffer, from source: Source, at time: CMTime) {
        guard let samples = Self.stereoSamples(of: sampleBuffer, foldToMono: source == .microphone) else { return }
        let startFrame = Int((time.seconds * Double(AudioTimelineMixer.sampleRate)).rounded())
        mixer.add(samples, from: source.rawValue, at: startFrame)
        enqueue { $0.drain() }
        writePending()
    }

    /// Writes what is still buffered and closes the track.
    func finish() async {
        enqueue { $0.flush() }
        let deadline = ContinuousClock.now + .seconds(10)
        while true {
            writePending()
            guard !pending.isEmpty, ContinuousClock.now < deadline else { break }
            try? await Task.sleep(for: .milliseconds(5))
        }
        input.markAsFinished()
    }

    private func enqueue(_ takeMix: (inout AudioTimelineMixer) -> [Float]) {
        let startFrame = mixer.emittedFrames
        let samples = takeMix(&mixer)
        if !samples.isEmpty, let buffer = Self.makeSampleBuffer(samples, startFrame: startFrame) {
            pending.append(buffer)
        }
    }

    private func writePending() {
        while let next = pending.first, input.isReadyForMoreMediaData {
            pending.removeFirst()
            // A failed append means the writer failed, which is reported when the recording is finalized.
            guard input.append(next) else {
                pending.removeAll()
                return
            }
        }
    }

    private static func makeSampleBuffer(_ samples: [Float], startFrame: Int) -> CMSampleBuffer? {
        let frameCount = samples.count / AudioTimelineMixer.channelCount
        guard let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)),
              let channelData = pcm.floatChannelData else { return nil }
        pcm.frameLength = AVAudioFrameCount(frameCount)
        samples.withUnsafeBufferPointer { channelData[0].update(from: $0.baseAddress!, count: samples.count) }

        let timescale = CMTimeScale(AudioTimelineMixer.sampleRate)
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: timescale),
            presentationTimeStamp: CMTime(value: CMTimeValue(startFrame), timescale: timescale),
            decodeTimeStamp: .invalid
        )
        var result: CMSampleBuffer?
        guard CMSampleBufferCreate(
            allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
            formatDescription: format.formatDescription, sampleCount: frameCount,
            sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &result
        ) == noErr, let result else { return nil }
        guard CMSampleBufferSetDataBufferFromAudioBufferList(
            result, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0,
            bufferList: pcm.audioBufferList
        ) == noErr else { return nil }
        return result
    }

    /// Interleaved stereo samples, or `nil` for anything but 48 kHz float PCM, which both sources are set up to deliver.
    private static func stereoSamples(of sampleBuffer: CMSampleBuffer, foldToMono: Bool) -> [Float]? {
        guard let description = CMSampleBufferGetFormatDescription(sampleBuffer),
              let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
              format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32,
              Int(format.mSampleRate) == AudioTimelineMixer.sampleRate else { return nil }
        let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frameCount > 0 else { return nil }

        return try? sampleBuffer.withAudioBufferList { list, _ -> [Float]? in
            var channels: [(data: UnsafePointer<Float>, stride: Int)] = []
            for buffer in list {
                let stride = Int(buffer.mNumberChannels)
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self), stride > 0,
                      Int(buffer.mDataByteSize) >= frameCount * stride * MemoryLayout<Float>.size else { return nil }
                for channel in 0..<stride {
                    channels.append((UnsafePointer(data + channel), stride))
                }
            }
            guard let left = channels.first else { return nil }

            var samples = [Float](repeating: 0, count: frameCount * 2)
            if foldToMono {
                // Audio interfaces often carry the voice on just one of many inputs, so don't average it away.
                let gain = 1 / Float(min(channels.count, 2))
                for frame in 0..<frameCount {
                    let sum = channels.reduce(Float(0)) { $0 + $1.data[frame * $1.stride] }
                    samples[frame * 2] = sum * gain
                    samples[frame * 2 + 1] = sum * gain
                }
            } else {
                let right = channels.count > 1 ? channels[1] : left
                for frame in 0..<frameCount {
                    samples[frame * 2] = left.data[frame * left.stride]
                    samples[frame * 2 + 1] = right.data[frame * right.stride]
                }
            }
            return samples
        }
    }
}
