# pingu

pingu is a small notification daemon for macOS. Claude Code, tskmstr, and any other tool can send it events. pingu shows each event on screen in a terminal-style overlay and can play a short sound or run a command.

Status: early design. There is no working code yet.

## How it will work

- `pingud` runs in the background as a launchd agent and listens on a Unix socket.
- `pingu send <event>` sends one event to the daemon. `pingu hook claude` reads a Claude Code hook payload from stdin and sends it on. Both return at once and fail silently when the daemon is not running, so they never block the caller.
- Each event is one line of JSON: `{"source", "event", "title", "body", "project"}`. Any language can send one.
- The daemon decides what to show. It suppresses events while the session's terminal has focus, stacks several events at once, draws on every screen, and dismisses after a few seconds. Clicking an event focuses the terminal it came from.

## Overlay

The default overlay is a log-tail panel: one monospace line per event, with a colored tag for each kind.

| Tag  | Meaning            |
|------|--------------------|
| OK   | task complete      |
| WAIT | needs your input   |
| FAIL | something failed   |
| DONE | a long job finished |

A one-line mode puts only the latest event in a thin bar along the bottom of the screen.

## Building

pingu is a Swift package built with a Nix flake. Build instructions will land with the first code.

## License

MIT. See [LICENSE](LICENSE).
