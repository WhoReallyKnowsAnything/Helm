import SwiftUI

/// The Cmd-, window: the accent colour (D-10), the conversation text font, the stage sessions and the Cadence roles.
struct AppSettingsView: View {
    @Environment(\.kitAccent) private var accent
    @AppStorage(ConversationFont.familyKey) private var family = ConversationFont.defaultFamily
    @AppStorage(ConversationFont.sizeKey) private var size = ConversationFont.defaultSize
    @State private var families = [ConversationFont.defaultFamily]

    private var shownSize: Binding<Double> {
        Binding(get: { ConversationFont(family: family, size: size).size }, set: { size = $0 })
    }

    var body: some View {
        Form {
            Section("Accent") {
                AccentPicker()
            }
            Section("Conversation text") {
                Picker("Font", selection: $family) {
                    if !families.contains(family) { Text("\(family) (missing)").tag(family) }
                    ForEach(families, id: \.self) { Text($0).tag($0) }
                }
                Stepper(value: shownSize, in: ConversationFont.sizes, step: 1) { Text("Size \(Int(shownSize.wrappedValue)) pt") }
            }
            Section("Stage sessions") {
                StageRow(name: StageRouting.utility, fallback: StageRouting.utilityFallback)
                StageRow(name: StageRouting.agile, fallback: StageRouting.agileFallback)
            }
            CadenceRolesSection()
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .tint(accent.fill)
        .background(Ink.background)
        .frame(width: Metric.settingsWidth)
        .fixedSize(horizontal: false, vertical: true)
        .preferredColorScheme(.dark)
        .task { families = await Task.detached { ConversationFont.loadFamilies() }.value }
    }
}

/// One stage: a model picker and an effort picker. Each stores its own key, so the board reads the choice back.
private struct StageRow: View {
    let name: String
    let base: StageRouting.Entry
    @AppStorage private var model: String?
    @AppStorage private var effort: String?

    init(name: String, fallback base: StageRouting.Entry) {
        self.name = name
        self.base = base
        _model = AppStorage(StageRouting.modelKey(name))
        _effort = AppStorage(StageRouting.effortKey(name))
    }

    private var shownModel: Binding<String> {
        Binding(get: { model ?? base.model ?? StageRouting.none }, set: { model = $0 })
    }

    private var shownEffort: Binding<String> {
        Binding(get: { effort ?? (model == nil ? base.effort : nil) ?? StageRouting.none }, set: { effort = $0 })
    }

    var body: some View {
        LabeledContent(name.capitalized) {
            HStack {
                Picker("Model", selection: shownModel) {
                    ForEach([StageRouting.none] + StageRouting.models, id: \.self) { Text($0).tag($0) }
                }
                Picker("Effort", selection: shownEffort) {
                    ForEach([StageRouting.none] + StageRouting.efforts, id: \.self) { Text($0).tag($0) }
                }
            }
            .labelsHidden()
        }
    }
}

/// The user-global Cadence roles. Nothing is stored in the app: the pickers show what the file holds.
private struct CadenceRolesSection: View {
    private static let models = StageRouting.models + ["fable"]

    @State private var roles: [String: CadenceConfig.Role] = [:]
    @State private var failure: String?
    @State private var busy = true

    var body: some View {
        Section("Cadence roles") {
            ForEach(CadenceConfig.agents, id: \.self) { agent in
                LabeledContent(agent) {
                    HStack {
                        picker("Model", agent, .model, Self.models, roles[agent]?.model)
                        picker("Effort", agent, .effort, StageRouting.efforts, roles[agent]?.effort)
                    }
                    .labelsHidden()
                    .disabled(busy)
                }
            }
            if let failure {
                Text(verbatim: failure).kitType(.meta).foregroundStyle(Ink.waiting).lineLimit(1).help(failure)
            }
            Text("A project's own Cadence settings override these.").kitType(.meta).foregroundStyle(Ink.muted)
                .task { await load() }
        }
    }

    private func picker(_ title: String, _ agent: String, _ field: CadenceGlobalRoles.Field, _ choices: [String], _ saved: String?) -> some View {
        let shown = saved ?? StageRouting.none
        let tags = [StageRouting.none] + choices
        return Picker(title, selection: Binding(get: { shown }, set: { if $0 != shown { write(agent, field, $0) } })) {
            ForEach(tags.contains(shown) ? tags : tags + [shown], id: \.self) { Text($0).tag($0) }
        }
    }

    private func write(_ agent: String, _ field: CadenceGlobalRoles.Field, _ value: String) {
        busy = true
        Task {
            let value = value == StageRouting.none ? nil : value
            await load(after: await Task.detached { CadenceGlobalRoles().write(agent, field, value) }.value)
        }
    }

    private func load(after writeFailure: String? = nil) async {
        let (read, located) = await Task.detached { (CadenceGlobalRoles().read(), CadenceLocator.locate()) }.value
        var readFailure: String?
        switch read {
        case .success(let saved): roles = saved
        case .failure(let failed):
            roles = [:]
            readFailure = failed.reason
        }
        var locateFailure: String?
        if case .failure(let failed) = located { locateFailure = failed.reason }
        failure = writeFailure ?? locateFailure ?? readFailure
        busy = false
    }
}

/// One swatch per accent. The choice goes through `AccentStore` and `@AppStorage` redraws every open window at once.
private struct AccentPicker: View {
    @AppStorage(AccentStore.key) private var stored = AccentChoice.default.rawValue

    var body: some View {
        LabeledContent("Accent") {
            HStack(spacing: Space.sm) {
                ForEach(AccentChoice.allCases) { choice in
                    let selected = choice.rawValue == stored
                    Button { AccentStore(defaults: .standard).choice = choice } label: {
                        Circle()
                            .fill(Ink.swatch(for: choice).fill)
                            .overlay { Circle().strokeBorder(selected ? Ink.text : Ink.border, lineWidth: selected ? Metric.focusRing : Metric.hairline) }
                            .frame(width: Metric.accentSwatch, height: Metric.accentSwatch)
                    }
                    .buttonStyle(.plain)
                    .help(choice.name)
                    .accessibilityLabel(choice.name)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }
}
