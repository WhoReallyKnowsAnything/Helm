import SwiftUI
import Testing
@testable import Helm

@MainActor
struct SessionTintTests {
    private func defaults() -> UserDefaults {
        let name = "SessionTintTests-" + UUID().uuidString
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    @Test func aTintBelongsToOnePathAndDefaultClearsIt() {
        let tint = SessionTint(defaults: defaults())
        tint.set(.red, for: "/a/out.jsonl")
        #expect(tint.choice(for: "/a/out.jsonl") == .red)
        #expect(tint.choice(for: "/b/out.jsonl") == nil)
        tint.set(nil, for: "/a/out.jsonl")
        #expect(tint.choice(for: "/a/out.jsonl") == nil)
    }

    @Test func parseIsCaseInsensitiveAndRejectsUnknownNames() {
        #expect(SessionTint.parse("RED").choice == .red && SessionTint.parse("RED").valid)
        #expect(SessionTint.parse("default").valid && SessionTint.parse("default").choice == nil)
        for bad in ["", "puce", "12"] { #expect(!SessionTint.parse(bad).valid, "\(bad)") }
    }

    private struct Probe: View {
        @Environment(\.kitAccent) private var accent
        var body: some View { Rectangle().fill(accent.fill).frame(width: 20, height: 20) }
    }

    @Test func theTintModifierDrawsTheSwatchOnlyWhereSet() throws {
        func centre<V: View>(_ view: V) throws -> NSColor {
            let rep = try RenderSupport.render(view, .fixed(CGSize(width: 20, height: 20)))
            return try #require(rep.colorAt(x: 10, y: 10)?.usingColorSpace(.sRGB))
        }
        func close(_ a: NSColor, _ colour: Color) throws -> Bool {
            let b = try #require(NSColor(colour).usingColorSpace(.sRGB))
            return abs(a.redComponent - b.redComponent) < 0.03 && abs(a.greenComponent - b.greenComponent) < 0.03 && abs(a.blueComponent - b.blueComponent) < 0.03
        }
        #expect(try close(centre(Probe().sessionTint(.red)), Ink.swatch(for: .red).fill))
        #expect(try close(centre(Probe().sessionTint(nil)), Ink.swatch(for: .lime).fill))
    }
}
