import Foundation

/// Which optional integrations are installed. Filesystem checks only: no launchctl, no process, no network.
enum OptionalIntegrations {
    /// Phase 8's install must write the sleep job's plist under this label (`<label>.plist` in `~/Library/LaunchAgents`).
    static let sleepAgentLabel = "io.github.whoreallyknowsanything.helm.sleep-job"

    static let defaultLaunchAgentsFolder = NSHomeDirectory() + "/Library/LaunchAgents"

    struct Flag: Equatable {
        var present: Bool
        /// Plain-language why it is missing; nil when present.
        var reason: String?
    }

    struct Status: Equatable {
        var cadence: Flag
        var ergo: Flag
        var sleepAgent: Flag

        var showsWorkflow: Bool { cadence.present }
    }

    static func check(
        pluginsFile: String = CadenceLocator.defaultPluginsFile,
        nodeSearchPath: String = OrchestratorPaths.searchPath,
        ergoScript: String = ErgoProxyLauncher.defaultScript,
        launchAgentsFolder: String = defaultLaunchAgentsFolder
    ) -> Status {
        let cadence: Flag
        switch CadenceLocator.locate(pluginsFile: pluginsFile, nodeSearchPath: nodeSearchPath) {
        case .success: cadence = Flag(present: true, reason: nil)
        case .failure(let failure): cadence = Flag(present: false, reason: failure.reason)
        }
        let ergo = ErgoProxyLauncher.isInstalled(script: ergoScript)
            ? Flag(present: true, reason: nil)
            : Flag(present: false, reason: "No executable Ergo script at \(ergoScript).")
        let plist = launchAgentsFolder + "/" + sleepAgentLabel + ".plist"
        let sleepAgent = CadenceLocator.isFile(plist)
            ? Flag(present: true, reason: nil)
            : Flag(present: false, reason: "No sleep job agent at \(plist).")
        return Status(cadence: cadence, ergo: ergo, sleepAgent: sleepAgent)
    }
}
