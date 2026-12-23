import Foundation

/// Finds node and the installed Cadence scripts. Read on every call and never cached, so a plugin update
/// (a new `installPath` in `installed_plugins.json`) is used by the next refresh with no rebuild.
enum CadenceLocator {
    struct Scripts: Equatable {
        var node: String
        var planning: String
        var config: String
        var agile: String
    }

    static let defaultPluginsFile = NSHomeDirectory() + "/.claude/plugins/installed_plugins.json"

    // Without CADENCE_CONVERT=off a 6.0.1+ read moves the project's settings and deletes .planning/config.json.
    static let environment = ["PATH": OrchestratorPaths.searchPath, "HOME": NSHomeDirectory(), "CADENCE_CONVERT": "off"]

    /// Node and the three scripts, or one plain-language reason.
    static func locate(
        pluginsFile: String = defaultPluginsFile, nodeSearchPath: String = OrchestratorPaths.searchPath
    ) -> Result<Scripts, Failure> {
        guard let node = OrchestratorPaths.nodePath(searchPath: nodeSearchPath) else {
            return .failure(Failure(reason: "node is not on the search list (\(nodeSearchPath))."))
        }
        guard let data = FileManager.default.contents(atPath: pluginsFile),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let plugins = root["plugins"] as? [String: Any],
              let entries = plugins["cadence@cadence"] as? [[String: Any]],
              let install = entries.lazy.compactMap({ $0["installPath"] as? String }).first
        else {
            return .failure(Failure(reason: "No cadence@cadence entry in \(pluginsFile)."))
        }
        let planning = install + "/cadence-core/bin/planning.mjs"
        let config = install + "/cadence-core/bin/config.mjs"
        let agile = install + "/cadence-core/bin/agile.mjs"
        for script in [planning, config, agile] where !isFile(script) {
            return .failure(Failure(reason: "Cadence script is missing: \(script)."))
        }
        return .success(Scripts(node: node, planning: planning, config: config, agile: agile))
    }

    struct Failure: Error, Equatable {
        var reason: String
    }

    static func isFile(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }
}
