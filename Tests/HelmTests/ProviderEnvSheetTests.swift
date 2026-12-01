import SwiftUI
import Testing
@testable import Helm

@MainActor
struct ProviderEnvSheetTests {
    private func home(_ text: String? = nil, mode: Int = 0o600) throws -> (home: String, file: String) {
        let copy = try SettingsFileWriterTests.tempCopy(text)
        let home = (copy as NSString).deletingLastPathComponent + "/home"
        try FileManager.default.createDirectory(atPath: home + "/.claude", withIntermediateDirectories: true)
        let file = home + "/.claude/settings.json"
        try FileManager.default.moveItem(atPath: copy, toPath: file)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file)
        return (home, file)
    }

    private let full = [
        "CLAUDE_CODE_USE_BEDROCK": "1", "AWS_REGION": "us-east-1", "AWS_PROFILE": "dev",
        "ANTHROPIC_DEFAULT_OPUS_MODEL": "m-opus", "ANTHROPIC_DEFAULT_SONNET_MODEL": "m-sonnet", "ANTHROPIC_DEFAULT_HAIKU_MODEL": "m-haiku",
    ]

    @Test func aFullBedrockFormWritesOnlyItsEnvKeys() throws {
        let (home, file) = try home(mode: 0o640)
        let before = SettingsFileWriterTests.bytes(file)
        #expect(ProviderEnvSheet.save(full, spec: ProviderEnvSheet.bedrock, home: home) == nil)
        let json = try #require(SettingsFileWriterTests.json(file))
        let env = try #require(json["env"] as? [String: String])
        #expect(env["EXAMPLE_PATH"] == "/usr/local/bin" && full.allSatisfy { env[$0.key] == $0.value })
        let order = ProviderEnvSheet.bedrock.fields.map(\.key)
        let added = order.map { ",\n    \"\($0)\": \"\(full[$0]!)\"" }.joined()
        #expect(SettingsFileWriterTests.onlyInserted(before, SettingsFileWriterTests.bytes(file), added))
        #expect(SettingsFileWriterTests.mode(file) == 0o640)
    }

    @Test func emptyFieldsWriteNothing() throws {
        let (home, file) = try home()
        let before = SettingsFileWriterTests.bytes(file)
        #expect(ProviderEnvSheet.save([:], spec: ProviderEnvSheet.bedrock, home: home) == nil)
        #expect(ProviderEnvSheet.save(["AWS_REGION": " "], spec: ProviderEnvSheet.bedrock, home: home) == nil)
        #expect(SettingsFileWriterTests.bytes(file) == before)
    }

    @Test func badValuesAndUnreadableFilesAreRefusedUntouched() throws {
        let (home, file) = try home()
        let before = SettingsFileWriterTests.bytes(file)
        for bad in [["AWS_REGION": "us east 1"], ["ANTHROPIC_DEFAULT_OPUS_MODEL": "a b"], ["CLAUDE_CODE_USE_BEDROCK": "yes"]] {
            // A good field before the bad one must not land either.
            #expect(ProviderEnvSheet.save(bad.merging(["AWS_PROFILE": "dev"]) { $1 }, spec: ProviderEnvSheet.bedrock, home: home) != nil)
            #expect(SettingsFileWriterTests.bytes(file) == before)
        }
        let (brokenHome, broken) = try self.home("not json")
        #expect(ProviderEnvSheet.save(full, spec: ProviderEnvSheet.bedrock, home: brokenHome) != nil)
        #expect(SettingsFileWriterTests.bytes(broken) == Array("not json".utf8))
    }

    @Test func aFullVertexFormWritesOnlyItsEnvKeysAndLeavesBedrockAlone() throws {
        let (home, file) = try home()
        #expect(ProviderEnvSheet.save(full, spec: ProviderEnvSheet.bedrock, home: home) == nil)
        let bedrock = try #require(SettingsFileWriterTests.json(file)?["env"] as? [String: String])
        let vertex = [
            "CLAUDE_CODE_USE_VERTEX": "1", "ANTHROPIC_VERTEX_PROJECT_ID": "my-project-1", "CLOUD_ML_REGION": "us-east5",
            "ANTHROPIC_DEFAULT_OPUS_MODEL": "m-opus",
        ]
        let before = SettingsFileWriterTests.bytes(file)
        #expect(ProviderEnvSheet.save(vertex, spec: ProviderEnvSheet.vertex, home: home) == nil)
        #expect(SettingsFileWriterTests.mode(file) == 0o600)
        let env = try #require(SettingsFileWriterTests.json(file)?["env"] as? [String: String])
        #expect(vertex.allSatisfy { env[$0.key] == $0.value })
        #expect(bedrock.allSatisfy { $0.key == "ANTHROPIC_DEFAULT_OPUS_MODEL" || env[$0.key] == $0.value })
        #expect(before != SettingsFileWriterTests.bytes(file))
        for bad in [["ANTHROPIC_VERTEX_PROJECT_ID": "X"], ["CLOUD_ML_REGION": "us east5"]] {
            let now = SettingsFileWriterTests.bytes(file)
            #expect(ProviderEnvSheet.save(bad, spec: ProviderEnvSheet.vertex, home: home) != nil)
            #expect(SettingsFileWriterTests.bytes(file) == now)
        }
    }

    @Test func theFormIsFilledFromTheExistingEnv() throws {
        let (home, _) = try home()
        #expect(ProviderEnvSheet.read(home: home)["EXAMPLE_PATH"] == "/usr/local/bin")
        let sheet = ProviderEnvSheet(spec: ProviderEnvSheet.bedrock, home: home, failure: .constant(nil))
        #expect(RenderSupport.distinctColours(try RenderSupport.render(sheet, .content(width: SheetWidth.medium))) > 1)
    }
}
