import AppKit
#if NATIVE_LIVE_ACTIVITY
import ActivityKit
#endif

/// Shows the recording indicator as a system Live Activity, which macOS 27.3+ places in the
/// Dynamic Island on Macs that have one.
@MainActor
final class RecordingLiveActivity {
    private var isShown = false

    /// Returns `false` when the system can't show the activity, so the caller can fall back.
    func start() async -> Bool {
        #if NATIVE_LIVE_ACTIVITY
        guard #available(macOS 27.3, *), ActivityAuthorizationInfo().areActivitiesEnabled else {
            return false
        }

        // The system only accepts new activities from the foreground app, so come forward
        // briefly and then hand focus back to whatever the user was working in.
        let previousApp = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)
        defer {
            if let previousApp, previousApp != .current {
                NSApp.yieldActivation(to: previousApp)
                previousApp.activate(from: .current, options: [])
            }
        }

        for _ in 0..<50 where !NSApp.isActive {
            try? await Task.sleep(for: .milliseconds(10))
        }

        // macOS blocks apps that ask too often for several seconds, so leave time between attempts.
        for _ in 0..<4 {
            do {
                _ = try Activity.request(
                    attributes: ScreenRecordingAttributes(startDate: Date()),
                    content: ActivityContent(state: .init(), staleDate: nil)
                )
                isShown = true
                return true
            } catch ActivityAuthorizationError.visibility {
                // The system hasn't registered us as the foreground app yet.
                try? await Task.sleep(for: .milliseconds(120))
            } catch {
                return false
            }
        }
        #endif
        return false
    }

    func end() {
        guard isShown else { return }
        isShown = false
        Task { await Self.endAll() }
    }

    /// Activities outlive the process, so clear any left behind by a crash.
    func endLeftovers() {
        Task { await Self.endAll() }
    }

    /// Blocks briefly so the activity is gone before the app quits.
    func endBeforeQuitting() {
        guard isShown else { return }
        isShown = false
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            await Self.endAll()
            done.signal()
        }
        _ = done.wait(timeout: .now() + 1)
    }

    private nonisolated static func endAll() async {
        #if NATIVE_LIVE_ACTIVITY
        guard #available(macOS 27.3, *) else { return }
        for activity in Activity<ScreenRecordingAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        #endif
    }
}
