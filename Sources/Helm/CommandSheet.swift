import SwiftUI

/// The per-session sheet for one native command (D-10). Live passes the init data so later plans fill their cases.
struct CommandSheet: View {
    let command: SlashMenu.Native
    var cwd = ""
    var sessionId: String?
    var mcpServers: [McpServer] = []
    /// The session's init `slash_commands`, listed by `/help`.
    var slashCommands: [String] = []
    /// The session's init `skills`, listed by `/skills`.
    var skills: [String] = []
    /// True once an `mcp_status` request went out for this session; the empty list then reads as loading.
    var mcpLoading = false
    /// Restarts the session on a past conversation id; nil for a session that cannot resume (a worker).
    var relaunch: (@MainActor (String) async throws -> Void)?
    /// The folder that holds `.claude/settings.json` and `.claude/projects`; tests pass a temp folder (D-01).
    var home = NSHomeDirectory()
    /// Runs `claude auth`; tests pass a fake so no process starts.
    var authRunner: AuthFlow.Runner = AuthFlow.claude
    /// Runs `claude` with a folder and timeout for `/doctor` and `/plugin`; tests pass a fake so no process starts.
    var cliRunner: ClaudeCLI.Runner = ClaudeCLI.claude
    /// Fetches the changelog text for `/release-notes` when the local cache has none; tests pass a fake.
    var fetch: (URL) async throws -> String = ReleaseNotesModel.fetchChangelog
    /// Opens the mobile page link; tests pass a recorder.
    var workspace: WorkspaceOpening = SystemWorkspace()
    /// Reads the folder's diff for `/diff`; the default runs git only, and tests pass a fake so no process starts.
    var diffLoader: (() async -> WorkspaceDiff.Result)?
    /// The folder chooser of `/add-dir`; tests pass a fake so no panel opens.
    var pickFolder: () -> String? = AddDirSheet.choose
    /// Sends a control request by subtype name and returns the response body as JSON text; nil when it fails or times out.
    var query: (String) async -> String? = { _ in nil }
    /// The session's background tasks, listed by `/tasks`.
    var tasks: [SessionTask] = []
    /// The session's user messages with their log ids, listed by `/rewind`.
    var userMarks: [UserMark] = []
    /// Restarts the session on its conversation up to a message; nil for a worker, and nil in `Live` while row 64's
    /// `--resume-session-at` verdict is invalidated (the sheet offers no Conversation scope then).
    var relaunchAt: (@MainActor (String, String) async throws -> Void)?
    /// Which parts of `/rewind` the verdicts validated; tests pass a synthetic one.
    var rewindVerdicts = RewindVerdicts.recorded
    /// Sends one control request with its fields and awaits the answer (the `/cd`, `/tasks` and `/rewind` sheets); tests pass a fake.
    var control: AppAction.ControlCall = { _, _ in nil }
    /// Restarts the session with claude flags and a note the rebuilt view starts with (`/teleport`); nil for a worker.
    var relaunchWithFlags: TeleportSheet.Relaunch?
    /// The folder chooser of `/cd`; tests pass a fake so no panel opens.
    var pickCwd: () -> String? = CwdSheet.choose
    /// Puts one line in the conversation's message line, for a sheet that closes itself.
    var notify: (String) -> Void = { _ in }
    let onClose: () -> Void
    @State private var failure: String?
    @State private var progress: String?

    var body: some View {
        KitSheetFrame(title: "/" + command.rawValue, width: [.diff, .hooks, .doctor, .plugin, .releaseNotes, .skills].contains(command) ? SheetWidth.large : SheetWidth.medium, failure: failure, progress: progress,
                      cancelTitle: "Close", cancel: onClose) {
            switch command {
            case .permissions: PermissionsSheet(cwd: cwd, home: home, failure: $failure)
            case .config: ConfigSheet(home: home, failure: $failure)
            case .resume:
                ResumeSheet(cwd: cwd, sessionId: sessionId, projects: home + "/.claude/projects", relaunch: relaunch,
                            failure: $failure, progress: $progress, onDone: onClose)
            case .mcp: McpSheet(servers: mcpServers, loading: mcpLoading)
            case .mobile: MobileSheet(workspace: workspace)
            case .help: HelpSheet(slashCommands: slashCommands)
            case .diff:
                DiffSheet(folder: cwd, load: diffLoader ?? { [cwd] in await WorkspaceDiff.load(folder: cwd) },
                          failure: $failure, progress: $progress)
            case .hooks: HooksSheet(cwd: cwd, home: home, query: query, failure: $failure, progress: $progress)
            case .memory: MemorySheet(cwd: cwd, home: home, workspace: workspace, query: query, failure: $failure, progress: $progress)
            case .sandbox: SandboxSheet(cwd: cwd, home: home, query: query, failure: $failure, progress: $progress)
            case .statusline: StatuslineSheet(cwd: cwd, home: home, failure: $failure)
            case .keybindings: KeybindingsSheet(home: home, workspace: workspace)
            case .addDir:
                AddDirSheet(cwd: cwd, home: home, sessionId: sessionId, relaunch: relaunch, pickFolder: pickFolder,
                            failure: $failure, progress: $progress, onDone: onClose)
            case .setupBedrock: ProviderEnvSheet(spec: ProviderEnvSheet.bedrock, home: home, failure: $failure)
            case .setupVertex: ProviderEnvSheet(spec: ProviderEnvSheet.vertex, home: home, failure: $failure)
            case .doctor:
                DoctorSheet(model: DoctorRun(runner: cliRunner, cwd: cwd, home: home), failure: $failure, progress: $progress)
            case .plugin:
                PluginSheet(model: PluginModel(runner: cliRunner, cwd: cwd, home: home), failure: $failure, progress: $progress)
            case .skills:
                SkillsSheet(initNames: skills, cwd: cwd, home: home, asksSession: true, query: query, progress: $progress)
            case .releaseNotes:
                ReleaseNotesSheet(model: ReleaseNotesModel(), home: home, fetch: fetch, workspace: workspace,
                                  failure: $failure, progress: $progress)
            case .cd:
                CwdSheet(cwd: cwd, call: control, pickFolder: pickCwd, failure: $failure, progress: $progress,
                         onDone: { notify($0); onClose() }, chosen: nil)
            case .rewind:
                RewindSheet(marks: userMarks, sessionId: sessionId, verdicts: rewindVerdicts, call: control, relaunchAt: relaunchAt,
                            failure: $failure, progress: $progress, onDone: { notify($0); onClose() })
            case .tasks: TasksSheet(tasks: tasks, call: control, failure: $failure)
            case .feedback: FeedbackSheet(call: control, failure: $failure, progress: $progress)
            case .teleport:
                TeleportSheet(relaunch: relaunchWithFlags, workspace: workspace, failure: $failure, progress: $progress, onDone: onClose)
            case .chrome:
                ChromeSheet(call: control, sessionId: sessionId, relaunch: relaunchWithFlags, failure: $failure, progress: $progress, onDone: onClose)
            case .ide:
                IdeSheet(home: home, sessionId: sessionId, relaunch: relaunchWithFlags, failure: $failure, progress: $progress, onDone: onClose)
            case .designLogin: DesignLoginSheet(call: control, workspace: workspace, failure: $failure, progress: $progress)
            case .login, .logout, .status: AuthSheet(mode: command, run: authRunner, failure: $failure, progress: $progress)
            }
        }
    }
}
