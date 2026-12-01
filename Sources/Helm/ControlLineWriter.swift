import Foundation

/// Builds and appends the session control lines (D-09): interrupt, set_model and the read-only mcp_status. The subtype is a closed enum, so no other
/// control request can be built here. Answers to permission requests belong to `ControlAnswerWriter` alone.
enum ControlLineWriter {
    enum Subtype: String, CaseIterable {
        case interrupt
        case setModel = "set_model"
        case mcpStatus = "mcp_status"
        // The rest are the `validated` verdicts of Tests/HelmTests/Fixtures/spike-verdicts.json (D-03).
        case getStatus = "get_status"
        case exportConversation = "export_conversation"
        case getWorkspaceDiff = "get_workspace_diff"
        case getHooksListing = "get_hooks_listing"
        case getMemoryDialog = "get_memory_dialog"
        case getSandboxDialog = "get_sandbox_dialog"
        case reloadPlugins = "reload_plugins"
        case getSkillsDialog = "get_skills_dialog"
        case setCwd = "set_cwd"
        case rewindFiles = "rewind_files"
        case setPermissionMode = "set_permission_mode"
        case stopTask = "stop_task"
        case submitFeedback = "submit_feedback"
        case remoteControl = "remote_control"
        case claudeAuthenticate = "claude_authenticate"
        case getChromeBrowsers = "get_chrome_browsers"

        /// The extra request fields the verdict records for this subtype; any other name is refused.
        var fields: Set<String> {
            switch self {
            case .setCwd: ["path"]
            case .rewindFiles: ["user_message_id", "dry_run"]
            case .setPermissionMode: ["mode"]
            case .stopTask: ["task_id"]
            case .submitFeedback: ["description", "surface", "draft_id", "type", "title", "area", "attach_transcript", "save_locally"]
            case .remoteControl: ["enabled", "name", "reattach_session_id", "keep_session_on_exit"]
            case .claudeAuthenticate: ["loginWithClaudeAi", "consoleProfile"]
            default: []
            }
        }
    }

    /// The names in `.planning/phases/3/MODELS.md` (ACCEPTED lines), in picker order.
    static let models = ["opus", "sonnet", "haiku", "opus[1m]", "sonnet[1m]"]
    /// The levels `claude --help` prints.
    static let efforts = ["low", "medium", "high", "xhigh", "max"]

    static func interruptLine(id: String = "app-" + UUID().uuidString) -> Data? { line(.interrupt, model: nil, id: id) }

    static func mcpStatusLine() -> Data? { line(.mcpStatus, model: nil) }

    /// A control request of `subtype` with `fields`; nil when a field name is not one the verdict records for it.
    static func requestLine(_ subtype: Subtype, fields: [String: Any] = [:], id: String = "app-" + UUID().uuidString) -> Data? {
        guard Set(fields.keys).isSubset(of: subtype.fields) else { return nil }
        var request = fields
        request["subtype"] = subtype.rawValue
        let object: [String: Any] = ["type": "control_request", "request_id": id, "request": request]
        return try? JSONSerialization.data(withJSONObject: object)
    }

    /// Blocks; callers run it off the main actor. A refused field name writes nothing.
    static func appendRequest(_ subtype: Subtype, fields: [String: Any] = [:], id: String = "app-" + UUID().uuidString, inbox: String) -> InboxDelivery.Outcome {
        guard let line = requestLine(subtype, fields: fields, id: id) else { return .refused("Unknown request field. Nothing was sent.") }
        return write(line, inbox: inbox)
    }

    static func setModelLine(_ model: String) -> Data? {
        models.contains(model) ? line(.setModel, model: model) : nil
    }

    private static func line(_ subtype: Subtype, model: String?, id: String = "app-" + UUID().uuidString) -> Data? {
        var request: [String: Any] = ["subtype": subtype.rawValue]
        if let model { request["model"] = model }
        let object: [String: Any] = ["type": "control_request", "request_id": id, "request": request]
        return try? JSONSerialization.data(withJSONObject: object)
    }

    /// Blocks; callers run these off the main actor.
    static func appendInterrupt(id: String = "app-" + UUID().uuidString, inbox: String) -> InboxDelivery.Outcome {
        write(interruptLine(id: id), inbox: inbox)
    }

    static func appendMcpStatus(inbox: String) -> InboxDelivery.Outcome { write(mcpStatusLine(), inbox: inbox) }

    static func appendSetModel(_ model: String, inbox: String) -> InboxDelivery.Outcome {
        guard models.contains(model) else { return .refused("Unknown model. Nothing was sent.") }
        return write(setModelLine(model), inbox: inbox)
    }

    static func appendEffort(_ level: String, inbox: String) -> InboxDelivery.Outcome {
        guard efforts.contains(level) else { return .refused("Unknown effort level. Nothing was sent.") }
        return InboxDelivery.append("/effort \(level)", inbox: inbox)
    }

    /// No O_CREAT, one write call: the same technique as `InboxDelivery`.
    private static func write(_ line: Data?, inbox: String) -> InboxDelivery.Outcome {
        guard var data = line else { return .failed("Could not build the control line.") }
        data.append(0x0A)
        let fd = Darwin.open(inbox, O_WRONLY | O_APPEND)
        guard fd >= 0 else { return .failed("Could not open the inbox: \(String(cString: strerror(errno)))") }
        defer { Darwin.close(fd) }
        let written = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, data.count) }
        guard written == data.count else {
            return .failed("Could not write to the inbox: \(written < 0 ? String(cString: strerror(errno)) : "short write")")
        }
        return .sent
    }
}
