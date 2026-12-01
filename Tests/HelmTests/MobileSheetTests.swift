import SwiftUI
import Testing
@testable import Helm

@MainActor
struct MobileSheetTests {
    @Test func qrImageIsWideForTheLinkAndNilForEmpty() throws {
        let image = try #require(MobileSheet.qrImage(MobileSheet.link.absoluteString))
        #expect(image.size.width >= 100)
        #expect(MobileSheet.qrImage("") == nil)
    }

    @Test func theLinkIsTheVerdictUrl() throws {
        #expect(try SpikeVerdicts.verdict("mobile").url == MobileSheet.link.absoluteString)
    }

    @Test func theSheetDrawsWithMoreThanOneColour() throws {
        let rep = try RenderSupport.render(MobileSheet(), .content(width: SheetWidth.medium))
        #expect(RenderSupport.distinctColours(rep) > 1)
    }

    @Test func allThreeNamesOpenTheSheet() {
        for name in ["mobile", "ios", "android"] { #expect(SlashMenu.action(for: "/\(name)") == .native(.mobile), "\(name)") }
    }
}
