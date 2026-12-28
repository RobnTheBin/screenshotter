import Foundation

/// Mixes live audio sources that arrive in independent, timestamped chunks into one continuous
/// interleaved stereo track. Gaps in a source become silence, so the mix never drifts from the video.
public struct AudioTimelineMixer: Sendable {
    public static let sampleRate = 48_000
    public static let channelCount = 2

    /// Timestamps wobble slightly between chunks; anything closer than this counts as contiguous,
    /// since moving samples around for it would be audible as clicks.
    static let jitterToleranceFrames = sampleRate / 50
    /// How long to wait for a source that has fallen silent before mixing without it.
    static let maxLagFrames = sampleRate

    /// Frame position of the start of `buffer`; everything before it has been handed out.
    public private(set) var emittedFrames = 0
    private var buffer: [Float] = []
    /// Where each source's next contiguous chunk belongs.
    private var sourceEnds: [Int]

    public init(sourceCount: Int) {
        sourceEnds = Array(repeating: 0, count: sourceCount)
    }

    /// Adds interleaved stereo `samples` of `source`, starting at `startFrame` on the shared timeline.
    public mutating func add(_ samples: [Float], from source: Int, at startFrame: Int) {
        let channels = Self.channelCount
        let frameCount = samples.count / channels
        let expected = sourceEnds[source]
        var start = startFrame
        var skipped = 0

        if abs(startFrame - expected) <= Self.jitterToleranceFrames {
            start = expected
        } else if startFrame < expected {
            // The source ran ahead of the timeline: drop the overlap instead of doubling it.
            skipped = expected - startFrame
            start = expected
        }
        if start < emittedFrames {
            skipped += emittedFrames - start
            start = emittedFrames
        }
        guard skipped < frameCount else { return }

        let end = start + frameCount - skipped
        let neededCount = (end - emittedFrames) * channels
        if buffer.count < neededCount {
            buffer.append(contentsOf: repeatElement(0, count: neededCount - buffer.count))
        }
        let destination = (start - emittedFrames) * channels
        let origin = skipped * channels
        for offset in 0..<((frameCount - skipped) * channels) {
            buffer[destination + offset] += samples[origin + offset]
        }
        sourceEnds[source] = end
    }

    /// Returns the part of the mix every source has contributed to, or an empty array.
    public mutating func drain() -> [Float] {
        let slowest = sourceEnds.min() ?? 0
        let fastest = sourceEnds.max() ?? 0
        return emit(upTo: max(slowest, fastest - Self.maxLagFrames))
    }

    /// Returns everything that is left, without waiting for slower sources.
    public mutating func flush() -> [Float] {
        emit(upTo: sourceEnds.max() ?? 0)
    }

    private mutating func emit(upTo frame: Int) -> [Float] {
        guard frame > emittedFrames else { return [] }
        let count = (frame - emittedFrames) * Self.channelCount
        let mixed = buffer.prefix(count).map(Self.softLimit)
        buffer.removeFirst(count)
        emittedFrames = frame
        return mixed
    }

    /// Leaves normal levels untouched and rounds off peaks, so loud system sound plus speech doesn't crackle.
    static func softLimit(_ sample: Float) -> Float {
        let knee: Float = 0.8
        let level = abs(sample)
        guard level > knee else { return sample }
        let limited = knee + (1 - knee) * tanh((level - knee) / (1 - knee))
        return sample < 0 ? -limited : limited
    }
}
