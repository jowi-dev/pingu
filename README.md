# pingu

pingu is a small notification daemon for macOS. Claude Code, tskmstr, and any other tool can send it events. pingu shows each event on screen in a terminal-style overlay and can play a short sound or run a command.

Status: early. The daemon, the CLI, routing, and the event log work. The on-screen overlay is not built yet.

## How it will work

- `pingud` runs in the background as a launchd agent and listens on a Unix socket.
- `pingu send <event>` sends one event to the daemon. `pingu hook claude` reads a Claude Code hook payload from stdin and sends it on. Both return at once and fail silently when the daemon is not running, so they never block the caller.
- Each event is one line of JSON. Any language can send one. See [Event format](#event-format).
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

## Sending events

`pingu send` sends one event and returns at once. It exits 0 and prints nothing even when the daemon is not running. A usage error prints usage to stderr and exits 2.

```sh
# Build the event from flags. --source defaults to "cli".
pingu send --event job_done --title "Deploy finished" --project shop --source tskmstr

# Or pass one JSON event line on stdin.
echo '{"source":"ci","event":"error","title":"Build failed"}' | pingu send -
```

To hook up Claude Code, add `pingu hook claude` as the command for the `Stop`, `Notification`, `PermissionRequest`, `PostToolUseFailure`, `PreCompact`, `SessionStart`, and `SessionEnd` hooks. The hook always exits 0 and never writes to stdout, so it cannot change what Claude does. It never reads or forwards prompt text.

You can also write a line straight to the socket, for example with `nc -U`.

## Event format

Each event is one line of JSON with snake_case keys.

| Key       | Type   | Required | Meaning |
|-----------|--------|----------|---------|
| `source`  | string | yes      | The sending tool, such as `claude` or `tskmstr`. |
| `event`   | string | yes      | The kind: `task_complete`, `needs_input`, `error`, `job_done`, `session_start`, `session_end`, or `context_limit`. The daemon rejects an unknown kind. |
| `title`   | string | yes      | A short headline. |
| `body`    | string | no       | One more line of text. |
| `project` | string | no       | The project name. |
| `detail`  | string | no       | The tail of a failed command's output. Keep it to the last 20 lines or 4 KB, whichever is smaller. The daemon enforces the same cap. |
| `session` | object | no       | Where the event came from, for click-to-focus: `terminal_bundle_id`, `tty`, and `cwd`, each optional. |
| `time`    | string | no       | An ISO 8601 timestamp. The daemon sets it on receipt when it is missing. |

```json
{"source":"claude","event":"needs_input","title":"Permission needed","body":"Bash","project":"pingu","session":{"tty":"/dev/ttys003","cwd":"/Users/me/src/pingu"}}
```

## Files

| Path | Purpose |
|------|---------|
| `~/.local/state/pingu/pingud.sock` | The daemon's socket. `$XDG_STATE_HOME` moves it. `$PINGU_SOCKET` overrides the full path. |
| `~/.local/state/pingu/events.log` | Every delivered event, one JSON line each, next to the socket. At 5 MB it moves to `events.log.1`. |
| `~/.config/pingu/config.json` | Optional settings, read once when the daemon starts. `$XDG_CONFIG_HOME` moves it. |

The config file is a JSON object. Unknown keys are ignored. A missing file gives the defaults. An invalid file logs an error and the daemon uses the defaults.

```json
{
  "events": { "session_start": false, "session_end": false },
  "repeat_window_seconds": 3
}
```

- `events` turns kinds on or off. Kinds that are not listed are on.
- `repeat_window_seconds` (default 3) collapses repeats. Two events repeat when they share a source, kind, project, and terminal (the session tty, or the cwd when there is no tty). The daemon delivers a repeat only after the window has passed.

## Building

pingu is a Swift package with no package dependencies, built with a Nix flake. Swift comes from Nix, not from Xcode.

```sh
nix develop -c swift build   # debug build
nix develop -c swift test    # run the tests
nix build                    # release build; binaries land in result/bin
```

The flake pins Swift through its own `nixpkgs-swift` input. Everything the build uses today comes from that input, so `nix flake update nixpkgs-swift` moves Swift and the rest of the build together. The main `nixpkgs` input supplies only `lib` for now; non-Swift tools added later come from it, so they can move without moving Swift. The flake also patches nixpkgs' swift-testing so its macro plugin loads on macOS releases older than the SDK. The first build compiles part of the Swift toolchain from source and can take a long time.

The code is split into two modules. `PinguCore` holds everything that also builds on Linux: the event format, the Claude hook mapping, routing, the socket, and the daemon. macOS-only code, such as the overlay, will live in `PinguMac`.

## License

MIT. See [LICENSE](LICENSE).
