import AppKit
import Sparkle

/// Updates: Sparkle reads the signed appcast attached to the latest GitHub release
/// (SUFeedURL in Info.plist), checks once a day, and installs only an update signed with
/// Listen's own key (SUPublicEDKey). This is Listen's only network request besides Claude,
/// which is off unless you turn it on.
@MainActor
enum Updates {
    private static let userDriverDelegate = GentleReminders()

    /// Started at launch; Sparkle then checks once a day by itself.
    static let updater = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: userDriverDelegate
    )

    static func start() { _ = updater }

    static func checkForUpdates() {
        // Listen has no windows of its own, so come forward for Sparkle's.
        NSApp.activate()
        updater.checkForUpdates(nil)
    }
}

/// Listen lives in the menu bar with no Dock icon, so a found update is shown gently:
/// Sparkle's window appears without taking focus from what you're dictating into.
private final class GentleReminders: NSObject, SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }
}
