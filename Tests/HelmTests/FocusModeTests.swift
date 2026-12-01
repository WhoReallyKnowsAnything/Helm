import Testing
@testable import Helm

struct FocusModeTests {
    @Test func onWithTheConversationHidesTheSidebarAndBothBars() {
        let layout = FocusMode.layout(on: true, showsConversation: true)
        #expect(!layout.showsSidebar && !layout.showsDispatchBar && !layout.showsPromptBar)
    }

    @Test func onWithAnotherScreenOrOffHidesNothing() {
        let all = FocusMode(showsSidebar: true, showsDispatchBar: true, showsPromptBar: true)
        #expect(FocusMode.layout(on: true, showsConversation: false) == all)
        #expect(FocusMode.layout(on: false, showsConversation: true) == all)
        #expect(FocusMode.layout(on: false, showsConversation: false) == all)
    }
}
