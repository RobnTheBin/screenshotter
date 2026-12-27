// Compiled into both the app and the widget extension (see scripts/build_app.sh); the system
// matches the two by type name. NATIVE_LIVE_ACTIVITY is set only when building with a macOS 27.3+ SDK.
#if NATIVE_LIVE_ACTIVITY
import ActivityKit
import Foundation

@available(macOS 27.3, *)
struct ScreenRecordingAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {}
    var startDate: Date
}
#endif
