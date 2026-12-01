import Foundation

/// One IDE connection found under `~/.claude/ide` (D-84). Only these fields are copied from a lock file: the file's other
/// keys, its auth token above all, never enter this value, so no view built on it can show them.
struct IdeConnection: Equatable, Identifiable {
    /// The lock file's name without `.lock`.
    let id: String
    let name: String
    let folders: [String]
    let pid: Int
    let isAlive: Bool
}

/// Reads `<home>/.claude/ide/*.lock`. Blocking file IO: callers run it off the main actor, as `ResumeList` is.
/// shortcut: SPIKE.md row 79 found no lock file on its machine, so its evidence names no keys; the three read here (`ideName`,
/// `workspaceFolders`, `pid`) are the ones Claude Code's IDE extensions write. Re-check them against a real lock file.
enum IdeStatus {
    /// Live connections first, then by name, then by file name.
    static func connections(home: String, isAlive: (Int) -> Bool = processExists) -> [IdeConnection] {
        let dir = URL(fileURLWithPath: home).appendingPathComponent(".claude/ide")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let found = files.filter { $0.pathExtension == "lock" }.compactMap { url -> IdeConnection? in
            guard let data = try? Data(contentsOf: url),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let name = object["ideName"] as? String, !name.isEmpty,
                  let pid = (object["pid"] as? NSNumber)?.intValue else { return nil }
            let folders = (object["workspaceFolders"] as? [Any])?.compactMap { $0 as? String } ?? []
            return IdeConnection(id: url.deletingPathExtension().lastPathComponent, name: name, folders: folders, pid: pid, isAlive: isAlive(pid))
        }
        return found.sorted { ($0.isAlive ? 0 : 1, $0.name, $0.id) < ($1.isAlive ? 0 : 1, $1.name, $1.id) }
    }

    /// `kill(pid, 0)` sends nothing; EPERM still means the process exists. A pid of 0 or less would signal a group, so it is not alive.
    static func processExists(_ pid: Int) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid_t(pid), 0) == 0 || errno == EPERM
    }
}
