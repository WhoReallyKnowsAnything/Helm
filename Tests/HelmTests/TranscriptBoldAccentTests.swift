import AppKit
import SwiftUI
import Testing
@testable import Helm

/// Bold words in assistant text take the chosen accent colour.
@MainActor
struct TranscriptBoldAccentTests {
    private func colour(of word: String, in markdown: String, accent: AccentSwatch = Ink.accent) -> NSColor? {
        let items: [ConversationItem] = [.assistant(id: "a", text: markdown, inProgress: false)]
        let text = TranscriptText.build(items, accent: accent, expanded: [])
        let at = (text.string as NSString).range(of: word).location
        return (text.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor)?.usingColorSpace(.sRGB)
    }

    private func same(_ a: NSColor?, _ color: Color) -> Bool {
        guard let a, let b = NSColor(color).usingColorSpace(.sRGB) else { return false }
        return abs(a.redComponent - b.redComponent) < 0.005 && abs(a.greenComponent - b.greenComponent) < 0.005
            && abs(a.blueComponent - b.blueComponent) < 0.005
    }

    @Test func aBoldRunTakesTheAccentAndPlainAndItalicRunsDoNot() {
        let md = "plainword **boldword** *italicword*"
        #expect(same(colour(of: "boldword", in: md), Ink.accent.text))
        #expect(!same(colour(of: "plainword", in: md), Ink.accent.text))
        #expect(!same(colour(of: "italicword", in: md), Ink.accent.text))
    }

    @Test func aDifferentAccentChoiceChangesTheBoldColour() {
        let blue = Ink.swatch(for: .blue)
        #expect(same(colour(of: "boldword", in: "**boldword**", accent: blue), blue.text))
        #expect(!same(colour(of: "boldword", in: "**boldword**", accent: blue), Ink.accent.text))
    }

    @Test func boldInsideCodeKeepsTheCodeColour() {
        #expect(!same(colour(of: "codeword", in: "```\n**codeword**\n```"), Ink.accent.text))
    }

    @Test func boldInsideALinkKeepsTheLinkStyling() {
        let items: [ConversationItem] = [.assistant(id: "a", text: "[**linkword**](https://example.com)", inProgress: false)]
        let text = TranscriptText.build(items, accent: Ink.accent, expanded: [])
        let at = (text.string as NSString).range(of: "linkword").location
        #expect(text.attribute(.link, at: at, effectiveRange: nil) != nil)
        #expect(text.attribute(.underlineStyle, at: at, effectiveRange: nil) != nil)
    }

    private func luminance(_ color: Color) -> CGFloat {
        let c = NSColor(color).usingColorSpace(.sRGB)!
        let lin = [c.redComponent, c.greenComponent, c.blueComponent].map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin[0] + 0.7152 * lin[1] + 0.0722 * lin[2]
    }

    /// The app draws one dark ground in every appearance, so the grounds checked are the transcript's own.
    @Test func everyAccentTextReachesFourPointFiveOnTheTranscriptGrounds() {
        for choice in AccentChoice.allCases {
            for ground in [Ink.background, Ink.claudeRowFill, Ink.youRowFill] {
                let (a, b) = (luminance(Ink.swatch(for: choice).text), luminance(ground))
                let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
                #expect(ratio >= 4.5, "\(choice) \(ground) is \(ratio)")
            }
        }
    }
}
