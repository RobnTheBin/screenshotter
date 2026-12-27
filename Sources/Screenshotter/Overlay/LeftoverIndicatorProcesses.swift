import Darwin
import Foundation

/// macOS keeps the Dynamic Island extension's process alive while an update replaces the app, and
/// then asks that outdated process, instead of the new version, to draw the indicator.
enum LeftoverIndicatorProcesses {
    private static let lastBuildKey = "lastLaunchedBuild"

    /// Stops extension processes from before an update. macOS starts the new version when needed.
    static func terminateAfterUpdate(defaults: UserDefaults = .standard) {
        guard let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              defaults.string(forKey: lastBuildKey) != build else { return }
        for pid in running() {
            kill(pid, SIGTERM)
        }
        defaults.set(build, forKey: lastBuildKey)
    }

    static func running() -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(max(0, Int(count))).filter { pid in
            // Not proc_pidpath, which can fail once the update has deleted the executable.
            launchPath(of: pid)?.hasSuffix(
                "/Screenshotter.app/Contents/PlugIns/RecordingActivityWidget.appex/Contents/MacOS/RecordingActivityWidget"
            ) == true
        }
    }

    /// The path a process was started from, or `nil` if it belongs to another user.
    private static func launchPath(of pid: pid_t) -> String? {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        // The buffer starts with the argument count, followed by the null-terminated path.
        let path = buffer.prefix(size).dropFirst(MemoryLayout<Int32>.size).prefix { $0 != 0 }
        return String(decoding: path, as: UTF8.self)
    }
}
