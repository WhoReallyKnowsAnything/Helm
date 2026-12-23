import Foundation
import Testing
@testable import Helm

@Suite struct CadenceConfigTests {
    private var values: String {
        let roles = CadenceConfig.agents.map { #""roles.\#($0).model":"sonnet","roles.\#($0).effort":"high""# }.joined(separator: ",")
        return #"{"ok":true,"values":{\#(roles)},"warnings":["retired key"]}"#
    }

    @Test func valuesParseAndWarningsAreIgnored() throws {
        let config = try CadenceConfig.parse(values).get()
        #expect(config.roles.count == 5)
        #expect(config.roles["cad-executor"] == .init(model: "sonnet", effort: "high"))
    }

    @Test func aSixAnswerWithNullModelsParses() throws {
        let roles = CadenceConfig.agents.map {
            let model = $0 == "cad-planner" ? #""opus""# : "null"
            return #""roles.\#($0).model":\#(model),"roles.\#($0).effort":"high""#
        }.joined(separator: ",")
        let config = try CadenceConfig.parse(
            #"{"ok":true,"values":{\#(roles)},"source":"global+repo","section":"/path"}"#).get()
        #expect(CadenceConfig.agents == ["cad-planner", "cad-plan-checker", "cad-executor", "cad-verifier", "cad-reviewer"])
        #expect(config.roles["cad-planner"] == .init(model: "opus", effort: "high"))
        #expect(config.roles["cad-executor"] == .init(model: nil, effort: "high"))
    }

    @Test func aNullEffortParses() throws {
        let nulls = values.replacingOccurrences(of: #""high""#, with: "null")
        let config = try CadenceConfig.parse(nulls).get()
        #expect(config.roles["cad-executor"] == .init(model: "sonnet", effort: nil))
    }

    @Test func oldKeysInTheAnswerAreIgnored() throws {
        let old = values.replacingOccurrences(
            of: #""values":{"#,
            with: #""values":{"workflow.plan_check":true,"roles.cad-assumptions-analyzer.model":"sonnet","#)
        #expect(try CadenceConfig.parse(old).get() == CadenceConfig.parse(values).get())
    }

    @Test func aMissingModelOrEffortKeyFails() {
        let noModel = values.replacingOccurrences(of: #""roles.cad-reviewer.model":"sonnet","#, with: "")
        let noEffort = values.replacingOccurrences(of: #","roles.cad-planner.effort":"high""#, with: "")
        for text in [noModel, noEffort] {
            #expect(text != values)
            guard case .failure = CadenceConfig.parse(text) else { Issue.record("expected failure for \(text)"); return }
        }
    }

    @Test func okFalseSurfacesReasonAndHint() {
        let json = #"{"ok":false,"reason":"unknown-key","detail":["x"],"hint":"run keys"}"#
        guard case .failure(let f) = CadenceConfig.parse(json) else { Issue.record("expected failure"); return }
        #expect(f.reason.contains("unknown-key"))
        #expect(f.reason.contains("run keys"))
    }

    @Test func missingValueAndGarbageGiveReasons() {
        guard case .failure = CadenceConfig.parse(#"{"ok":true,"values":{}}"#) else { Issue.record("expected failure"); return }
        guard case .failure = CadenceConfig.parse("boom") else { Issue.record("expected failure"); return }
    }
}
