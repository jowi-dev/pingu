import PinguCore
import Testing

@Suite struct TmuxFocusTests {
    let session = SessionInfo(tmuxSocket: "/run/user/1000/tmux-1000/default", tmuxPane: "%81")

    @Test func listClientsArgumentsUseTheEventsSocket() {
        #expect(
            TmuxFocus.arguments(socket: "/run/user/1000/tmux-1000/default") == [
                "tmux", "-S", "/run/user/1000/tmux-1000/default", "list-clients", "-F",
                "#{client_flags} #{pane_id}",
            ])
    }

    @Test func focusedClientShowingThePaneMeansFocused() {
        let output = "attached,UTF-8 %12\nattached,focused,UTF-8 %81\n"
        #expect(TmuxFocus.isPaneFocused("%81", listClientsOutput: output))
    }

    @Test func unfocusedClientOrOtherPaneIsNotFocused() {
        #expect(!TmuxFocus.isPaneFocused("%81", listClientsOutput: "attached,UTF-8 %81\n"))
        #expect(!TmuxFocus.isPaneFocused("%81", listClientsOutput: "attached,focused,UTF-8 %812\n"))
        #expect(!TmuxFocus.isPaneFocused("%81", listClientsOutput: ""))
    }

    @Test func isFocusedRunsTmuxForTheEventsSession() {
        let focused = TmuxFocus.isFocused(session: session) { command in
            command == TmuxFocus.arguments(socket: "/run/user/1000/tmux-1000/default")
                ? "attached,focused,UTF-8 %81\n" : nil
        }
        #expect(focused)
    }

    @Test func missingTmuxFieldsOrFailedCommandMeansNotFocused() {
        #expect(!TmuxFocus.isFocused(session: nil) { _ in "attached,focused %81" })
        #expect(!TmuxFocus.isFocused(session: SessionInfo(tmuxPane: "%81")) { _ in "attached,focused %81" })
        #expect(!TmuxFocus.isFocused(session: session) { _ in nil })
    }
}
