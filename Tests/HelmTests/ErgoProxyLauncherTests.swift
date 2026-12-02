import Foundation
import Testing
@testable import Helm

struct ErgoProxyLauncherTests {
    @Test func aMissingScriptRunsNothing() {
        #expect(ErgoProxyLauncher.start(script: "/nonexistent/ergo.sh") == false)
    }

    @Test func aNonExecutableScriptRunsNothing() throws {
        let path = NSTemporaryDirectory() + "ergo-\(UUID().uuidString).sh"
        try "#!/bin/zsh\ntouch \(path).ran\n".write(toFile: path, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(atPath: path) }
        #expect(ErgoProxyLauncher.start(script: path) == false)
        #expect(!FileManager.default.fileExists(atPath: path + ".ran"))
    }

    @Test func anExecutableScriptIsStartedWithUpAndAFailureDoesNotThrow() throws {
        let path = NSTemporaryDirectory() + "ergo-\(UUID().uuidString).sh"
        let marker = path + ".args"
        try "#!/bin/zsh\necho \"$@\" > \(marker)\nexit 1\n".write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
        defer { try? FileManager.default.removeItem(atPath: path); try? FileManager.default.removeItem(atPath: marker) }
        #expect(ErgoProxyLauncher.start(script: path) == true)
        for _ in 0..<50 where !FileManager.default.fileExists(atPath: marker) { Thread.sleep(forTimeInterval: 0.1) }
        #expect((try? String(contentsOfFile: marker, encoding: .utf8)) == "up\n")
    }
}
