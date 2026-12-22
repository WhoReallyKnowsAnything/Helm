import Foundation
import OSLog

/// Starts the Ergo proxy at launch so `DISPATCH_MODEL=ergo` workers find it up. Never stops it.
/// Delete this file and the one call in `AppDelegate` to drop Ergo.
enum ErgoProxyLauncher {
    static let defaultScript = NSHomeDirectory() + "/.config/helm-ergo/ergo.sh"

    static func isInstalled(script: String = defaultScript) -> Bool {
        FileManager.default.isExecutableFile(atPath: script)
    }

    /// Runs `zsh <script> up` detached (it blocks up to 40 s). Returns false when the script is missing or not executable.
    @discardableResult
    static func start(script: String = defaultScript) -> Bool {
        guard isInstalled(script: script) else { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = [script, "up"]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { done in
            if done.terminationStatus != 0 {
                Logger(subsystem: "Helm", category: "ergo").error("ergo.sh up exited \(done.terminationStatus)")
            }
        }
        do { try p.run() } catch {
            Logger(subsystem: "Helm", category: "ergo").error("ergo.sh up did not start: \(error.localizedDescription)")
            return false
        }
        return true
    }
}
