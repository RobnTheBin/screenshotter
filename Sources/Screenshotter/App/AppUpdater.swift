import Foundation
import Sparkle

/// Offers new GitHub releases through Sparkle. Only release builds have a feed URL in their
/// Info.plist, so local and CI development builds never replace themselves.
@MainActor
public final class AppUpdater: NSObject, ObservableObject {
    /// Version of a new release found in the background that the user hasn't dealt with yet.
    @Published public private(set) var availableVersion: String?
    @Published public var checksAutomatically = false {
        didSet {
            guard let updater = controller?.updater,
                  updater.automaticallyChecksForUpdates != checksAutomatically else { return }
            updater.automaticallyChecksForUpdates = checksAutomatically
        }
    }

    /// Whether relaunching or showing a window now would disrupt a capture.
    public var isBusy: () -> Bool = { false }

    public var isEnabled: Bool { controller != nil }

    public let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"

    private var controller: SPUStandardUpdaterController?

    public func start() {
        guard controller == nil,
              Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        let controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: self,
            userDriverDelegate: self
        )
        self.controller = controller
        checksAutomatically = controller.updater.automaticallyChecksForUpdates
    }

    /// Checks for updates, or brings an already found update to the front.
    public func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }
}

extension AppUpdater: SPUUpdaterDelegate {
    public func updater(
        _ updater: SPUUpdater,
        shouldPostponeRelaunchForUpdate item: SUAppcastItem,
        untilInvokingBlock installHandler: @escaping () -> Void
    ) -> Bool {
        guard isBusy() else { return false }
        Task { @MainActor [weak self] in
            while self?.isBusy() == true {
                try? await Task.sleep(for: .seconds(1))
            }
            installHandler()
        }
        return true
    }
}

extension AppUpdater: @preconcurrency SPUStandardUserDriverDelegate {
    public var supportsGentleScheduledUpdateReminders: Bool { true }

    public func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        !isBusy()
    }

    public func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        // Sparkle opens scheduled updates behind other apps' windows, so point to them from the menu bar.
        if !state.userInitiated {
            availableVersion = update.displayVersionString
        }
    }

    public func standardUserDriverWillFinishUpdateSession() {
        availableVersion = nil
    }
}
