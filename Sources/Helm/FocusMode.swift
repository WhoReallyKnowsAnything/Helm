/// `/focus` (D-42): which chrome shows. "Board" means the sidebar with its splitter, the dispatch bar above the screen and the
/// dispatch prompt bar below it; `SessionScreen` is not touched, so a hold or request card that waits on the user stays.
/// Focus applies only while the conversation shows, so a screen change can never leave the user with no way back or to `/focus`.
struct FocusMode: Equatable {
    let showsSidebar: Bool
    let showsDispatchBar: Bool
    let showsPromptBar: Bool

    static func layout(on: Bool, showsConversation: Bool) -> FocusMode {
        let hidden = on && showsConversation
        return FocusMode(showsSidebar: !hidden, showsDispatchBar: !hidden, showsPromptBar: !hidden)
    }

    /// The message line after a toggle.
    static func message(on: Bool) -> String { on ? "Focus on, run /focus again to restore" : "Focus off" }
}
