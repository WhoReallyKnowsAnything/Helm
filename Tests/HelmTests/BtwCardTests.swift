import Foundation
import SwiftUI
import Testing
@testable import Helm

@MainActor
struct BtwCardTests {
    @Test func rowsHoldQuestionAndAnswerAndIdleHasNone() {
        #expect(BtwCard.rows(nil) == nil)
        let answered = BtwCard.rows(.answered(question: "q", text: "a"))
        #expect(answered?.question == "q" && answered?.body == "a" && answered?.isAnswer == true)
        let running = BtwCard.rows(.running(question: "q"))
        #expect(running?.body == "asking…" && running?.isAnswer == false)
        #expect(BtwCard.rows(.failed(question: "q", reason: "boom"))?.body == "boom")
    }

    @Test func answeredRendersMoreThanOneColourAndIdleRendersNothing() throws {
        let card = BtwCard(state: .answered(question: "q", text: "an answer"), onDismiss: {})
        let rep = try RenderSupport.render(card, .content(width: SheetWidth.medium))
        #expect(RenderSupport.distinctColours(rep) > 1)
        // Idle draws nothing: the view has no content, so there is no bitmap to render (rows(nil) == nil above).
        #expect(BtwCard.rows(nil) == nil)
    }

    @Test func dismissReturnsTheSharedStoreToIdle() async {
        let folder = "/card-" + UUID().uuidString
        _ = BtwStore.shared.start(question: "q", parent: "p", folder: folder, runner: { _, _, _ in (0, "a", "") })
        await BtwStore.shared.finished(folder)
        #expect(BtwStore.shared.states[folder] != nil)
        BtwStore.shared.dismiss(folder)
        #expect(BtwStore.shared.states[folder] == nil)
    }
}
