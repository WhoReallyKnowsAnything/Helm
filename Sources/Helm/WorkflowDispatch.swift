import Foundation

/// The one inbox line a board press sends (D-07). Pure: no I/O, no text from a project file enters the line unchecked.
/// Grammar: `Cadence stage: ` then ordered `name=value` fields: skill, optional arg, model, effort.
enum WorkflowDispatch {
    static let prefix = "Cadence stage: "

    enum Refusal: Error, Equatable {
        case badRouting(String)
        case badChip(String)
        case tooLong(Int)

        var message: String {
            switch self {
            case .badRouting(let text): return text
            case .badChip(let text): return text
            case .tooLong(let count): return "Too long to send: \(count) of \(InboxDelivery.requestMaxLength) characters"
            }
        }
    }

    /// What a skill takes. A row is data: the shape picks the check, no per-skill branch.
    enum Shape { case bare, text, optionalText, path, config, brief }

    static let nextSkill = "/cadence:cad-next"
    static let releaseSkill = "/cadence:cad-release"
    static let landSkill = "/cadence:cad-land"
    static let docsVerifySkill = "/cadence:cad-docs-verify"
    static let whySkill = "/cadence:cad-why"
    static let configSkill = "/cadence:cad-config"
    static let agileSkill = "/cadence:cad-agile"
    static let seldonSkill = "/seldon:seldon"
    static let textMaxLength = 2000
    static let seldonRoot = ".planning/seldon"

    /// The 16 skills (D-05). Nothing outside this table can be sent.
    static let skills: [(skill: String, shape: Shape)] = [
        (nextSkill, .bare), (releaseSkill, .bare), (landSkill, .bare), (docsVerifySkill, .bare),
        ("/cadence:cad-task", .text), ("/cadence:cad-debug", .text), ("/cadence:cad-capture", .text), ("/cadence:cad-spike", .text),
        ("/cadence:cad-backlog", .optionalText), (seldonSkill, .optionalText),
        (whySkill, .path), ("/cadence:cad-plan-review", .path), ("/cadence:cad-minimalism-review", .path),
        ("/cadence:cad-decision-review", .path), (configSkill, .config), (agileSkill, .brief),
    ]

    /// `.planning/seldon` or `.planning/seldon/<slug>`, slug `[a-z0-9-]+` (ASCII only, never cleaned).
    static func isSeldonFolder(_ folder: String) -> Bool {
        if folder == seldonRoot { return true }
        guard folder.hasPrefix(seldonRoot + "/") else { return false }
        let slug = folder.dropFirst(seldonRoot.count + 1)
        return !slug.isEmpty && slug.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
    }

    private static func untrusted(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.count <= textMaxLength
            && !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) })
            && !text.split(separator: " ").contains(where: { $0.hasPrefix("--") })
    }

    /// Relative and inside the project. Only cad-why takes a `:<line>` suffix.
    private static func isProjectPath(_ text: String, lineSuffix: Bool) -> Bool {
        var path = text
        if lineSuffix, let suffix = path.range(of: #":[0-9]+\z"#, options: .regularExpression) { path.removeSubrange(suffix) }
        return path.range(of: #"\A[A-Za-z0-9._/-]+\z"#, options: .regularExpression) != nil
            && !path.hasPrefix("/") && !path.hasPrefix("-") && !path.split(separator: "/").contains("..")
    }

    /// Fields in order: skill, optional arg, model, effort. An argument is refused, never cleaned: flattening it would
    /// change its meaning. Config pairs arrive as `key=value` tokens joined by 1 space.
    static func line(skill: String, argument: String? = nil, routing: StageRouting.Entry) -> Result<String, Refusal> {
        guard let shape = skills.first(where: { $0.skill == skill })?.shape else {
            return .failure(.badChip("\(skill) is not a board skill, so nothing was sent."))
        }
        if let refusal = routing.refusal { return .failure(.badRouting(refusal)) }
        var arg = argument
        switch shape {
        case .bare:
            guard argument == nil else { return .failure(.badChip("\(skill) takes no argument.")) }
        case .text, .optionalText:
            if argument == nil, shape == .optionalText { break }
            guard let argument, untrusted(argument) else {
                return .failure(.badChip("The text is empty, too long, holds a control character or holds a -- token, so nothing was sent."))
            }
        case .path:
            guard let argument, isProjectPath(argument, lineSuffix: skill == whySkill) else {
                return .failure(.badChip("The path must be a relative path inside the project, so nothing was sent."))
            }
        case .config:
            switch configPairs(argument ?? "") {
            case .success(let text): arg = text
            case .failure(let refusal): return .failure(refusal)
            }
        case .brief:
            if let argument, !(argument.hasPrefix("--brief ") && isSeldonFolder(String(argument.dropFirst("--brief ".count)))) {
                return .failure(.badChip("The brief must be --brief \(seldonRoot)[/<name>], the name only a-z, 0-9 and -, so nothing was sent."))
            }
        }
        var fields = [("skill", skill)]
        if let arg { fields.append(("arg", arg)) }
        fields += [("model", routing.model ?? "none"), ("effort", routing.effort ?? "none")]
        let text = prefix + fields.map { "\($0.0)=\($0.1)" }.joined(separator: " ")
        let count = text.unicodeScalars.count
        return count > InboxDelivery.requestMaxLength ? .failure(.tooLong(count)) : .success(text)
    }

    /// Each token must be a recommended key with its recommended value (D-05: that table is the allowlist). A token
    /// that starts with a double dash cannot match a key, so it is refused. Output is in table order.
    private static func configPairs(_ argument: String) -> Result<String, Refusal> {
        let tokens = argument.split(separator: " ", omittingEmptySubsequences: false)
        var picked: [(index: Int, text: String)] = []
        for token in tokens {
            let parts = token.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2, !token.hasPrefix("--"),
                  let index = CadenceConfigCheck.recommended.firstIndex(where: { $0.key == parts[0] }),
                  CadenceConfigCheck.recommended[index].value.text == parts[1] else {
                return .failure(.badChip("\"\(token)\" is not a recommended setting, so nothing was sent."))
            }
            picked.append((index, String(token)))
        }
        guard !picked.isEmpty else { return .failure(.badChip("No settings to fix, so nothing was sent.")) }
        return .success(picked.sorted { $0.index < $1.index }.map(\.text).joined(separator: " "))
    }

    /// The text after `/cadence:`. The Seldon skill has no Cadence prefix: its label is `seldon`.
    static func label(skill: String) -> String {
        skill == seldonSkill ? "seldon" : skill.replacingOccurrences(of: "/cadence:", with: "")
    }
}
