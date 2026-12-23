import Testing
@testable import Helm

@Suite struct RunRecordRenderTests {
    private let fixture = """
    {"ok":true,"file":".planning/trace.jsonl","corr":"1-ec9f64c","capped":false,"counts":{"lifecycle":7,"outcome":2}}
    """

    private func parsed(_ text: String) -> RunRecordRender? {
        if case .success(let r) = RunRecordRender.parse(text) { return r }
        return nil
    }

    @Test func figuresAreRelayed() throws {
        let r = try #require(parsed(fixture))
        #expect(r.lifecycle == "7" && r.outcome == "2")
        #expect(r.file == ".planning/trace.jsonl" && r.capped == "false" && r.rotated == nil)
    }

    @Test func anOmittedFigureStaysAbsent() throws {
        let r = try #require(parsed(#"{"ok":true,"file":"f","counts":{"outcome":2}}"#))
        #expect(r.lifecycle == nil && r.malformed == nil && r.reviews == nil)
    }

    @Test func failuresGiveAReason() {
        for text in ["", "not json", #"{"ok":false,"reason":"no trace","hint":"run something"}"#] {
            guard case .failure(let f) = RunRecordRender.parse(text) else { Issue.record("expected failure"); continue }
            #expect(!f.reason.isEmpty)
        }
    }
}
