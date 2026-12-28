import Testing
@testable import ScreenshotterCore

@Suite("AudioTimelineMixer Tests")
struct AudioTimelineMixerTests {
    private func chunk(_ value: Float, frames: Int) -> [Float] {
        Array(repeating: value, count: frames * 2)
    }

    @Test("Sources are summed, and only the part both have delivered is handed out")
    func mixesOverlap() {
        var mixer = AudioTimelineMixer(sourceCount: 2)
        mixer.add(chunk(0.25, frames: 1000), from: 0, at: 0)
        #expect(mixer.drain().isEmpty)
        mixer.add(chunk(0.5, frames: 600), from: 1, at: 0)
        #expect(mixer.drain() == chunk(0.75, frames: 600))
        #expect(mixer.emittedFrames == 600)
        #expect(mixer.flush() == chunk(0.25, frames: 400))
        #expect(mixer.flush().isEmpty)
    }

    @Test("Small timestamp wobble doesn't leave gaps or overlaps")
    func absorbsJitter() {
        var mixer = AudioTimelineMixer(sourceCount: 1)
        mixer.add(chunk(0.5, frames: 1000), from: 0, at: 3)
        mixer.add(chunk(0.5, frames: 1000), from: 0, at: 998)
        mixer.add(chunk(0.5, frames: 1000), from: 0, at: 2005)
        #expect(mixer.flush() == chunk(0.5, frames: 3000))
    }

    @Test("Real gaps become silence")
    func keepsGaps() {
        var mixer = AudioTimelineMixer(sourceCount: 1)
        mixer.add(chunk(0.5, frames: 100), from: 0, at: 0)
        mixer.add(chunk(0.5, frames: 100), from: 0, at: 5000)
        #expect(mixer.flush() == chunk(0.5, frames: 100) + chunk(0, frames: 4900) + chunk(0.5, frames: 100))
    }

    @Test("A source running ahead of its timestamps is trimmed, not doubled")
    func trimsOverlap() {
        var mixer = AudioTimelineMixer(sourceCount: 1)
        mixer.add(chunk(0.5, frames: 5000), from: 0, at: 0)
        mixer.add(chunk(0.5, frames: 5000), from: 0, at: 3000)
        #expect(mixer.flush() == chunk(0.5, frames: 8000))
    }

    @Test("Audio from before the first video frame is dropped")
    func dropsAudioBeforeStart() {
        var mixer = AudioTimelineMixer(sourceCount: 1)
        mixer.add(chunk(0.5, frames: 1000), from: 0, at: -5000)
        #expect(mixer.flush().isEmpty)
        mixer.add(chunk(0.5, frames: 5000), from: 0, at: -3000)
        #expect(mixer.flush() == chunk(0.5, frames: 2000))
    }

    @Test("A stalled source holds the mix back for a limited time, and can rejoin")
    func survivesStalledSource() {
        let lag = AudioTimelineMixer.maxLagFrames
        var mixer = AudioTimelineMixer(sourceCount: 2)
        mixer.add(chunk(0.25, frames: lag + 500), from: 0, at: 0)
        #expect(mixer.drain() == chunk(0.25, frames: 500))
        mixer.add(chunk(0.5, frames: 1000), from: 1, at: lag)
        #expect(mixer.flush() == chunk(0.25, frames: lag - 500) + chunk(0.75, frames: 500) + chunk(0.5, frames: 500))
    }

    @Test("Loud mixes stay within range without changing normal levels")
    func limitsPeaks() {
        #expect(AudioTimelineMixer.softLimit(0.6) == 0.6)
        #expect(AudioTimelineMixer.softLimit(-0.8) == -0.8)
        #expect(AudioTimelineMixer.softLimit(1.2) > 0.9)
        #expect(AudioTimelineMixer.softLimit(4) <= 1)
        #expect(AudioTimelineMixer.softLimit(-4) >= -1)
    }
}
