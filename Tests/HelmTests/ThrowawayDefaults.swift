import Foundation

extension UserDefaults {
    /// An empty suite for one test. The name is an absolute path, so cfprefsd writes the plist to the temp folder
    /// and not to ~/Library/Preferences, where `removePersistentDomain` leaves the file behind.
    static func throwaway() -> UserDefaults {
        UserDefaults(suiteName: NSTemporaryDirectory() + "gui-test-defaults-" + UUID().uuidString)!
    }
}
