# pingu

pingu is a small notification daemon for macOS and Linux. Claude Code, tskmstr, and any other tool can send it events. pingu shows each event on screen in a terminal-style overlay and can play a short sound or run a command.

Status: early. The daemon, the CLI, routing, the event log, the on-screen overlay, sounds, and the launchd agent work. On Linux, the overlay, sounds, and the systemd user unit work. See [Linux](#linux) for what differs there.

## How it works

- `pingud` runs in the background, as a launchd agent on macOS or a systemd user service on Linux, and listens on a Unix socket.
- `pingu send <event>` sends one event to the daemon. `pingu hook claude` reads a Claude Code hook payload from stdin and sends it on. Both return at once and fail silently when the daemon is not running, so they never block the caller.
- Each event is one line of JSON. Any language can send one. See [Event format](#event-format).
- The daemon decides what to show. It suppresses events while the session's terminal has focus, stacks several events at once, draws on every screen, and dismisses after a few seconds. Clicking an event focuses the terminal it came from.

## Overlay

The default overlay is a log-tail panel: one monospace line per event, with a colored tag for each kind.

![The stream-mode overlay showing four events: OK, WAIT, FAIL, and DONE](docs/overlay-stream.png)

| Tag  | Meaning            |
|------|--------------------|
| OK   | task complete      |
| WAIT | needs your input   |
| FAIL | something failed   |
| DONE | a long job finished |
| WARN | context limit reached |
| INFO | session started or ended |

**Stream mode**, the default, draws a black panel near the top of every screen. A header reads `$ tail -f ~/.local/state/pingu/events.log`. Each event is one row of time, tag, project, source, and message, newest at the bottom. Older rows dim in 10% steps, but never below 70% opacity.

**One-line mode** draws a thin bar along the bottom edge of every screen. It shows only the latest event: the tag in inverted colors, then the project, source, and message, then a "+N more" count of the other events since the bar opened.

Both modes behave the same way:

- The overlay never takes keyboard focus, so typing in the frontmost app is never interrupted.
- Events that arrive while the overlay is open are appended to it.
- The overlay closes 4 seconds after the last event.
- Clicking an event brings its terminal to the front. For iTerm2 it also selects the tab whose session has the event's tty. The first iTerm2 click asks for Automation permission once; nothing needs Accessibility permission.
- An event from the terminal that is already frontmost shows no overlay and plays no sound. For iTerm2 the event's tab must also be the current tab.

The overlay uses JetBrains Mono when it is installed and the system monospace font otherwise.

`overlay.theme` in the config file (see [Files](#files)) picks the overlay's colors:

- **`default`** draws white text on a black panel, with a different color for each tag, as in the table above.
- **`amber-crt`** looks like an old amber phosphor monitor. It draws all text, tags, and the panel border in amber (`#ffb000`) on near-black (`#0e0a04`). Text has a soft glow, and the panel has faint scan lines and darker edges. Because every tag is the same color, the tag's shape shows how urgent it is: WAIT, FAIL, and WARN are inverted (dark text on an amber block), and OK, DONE, and INFO are drawn in brackets, as `[OK]`. This applies in both modes.

## Installing

`pingu install` writes a LaunchAgent at `~/Library/LaunchAgents/dev.jowi.pingud.plist` and loads it. launchd starts `pingud` at once and at every login, and restarts it if it crashes. The agent runs the `pingud` that sits next to the `pingu` you ran, so run `pingu install` from a stable path such as `~/.nix-profile/bin/pingu`, not from a Nix store path that garbage collection can delete. If `XDG_STATE_HOME`, `XDG_CONFIG_HOME`, or `PINGU_SOCKET` is set, the agent passes the same value to the daemon. The daemon's stderr goes to `pingud.log` next to the socket.

```sh
nix profile install .   # or any other way to put pingu and pingud on PATH
pingu install           # start pingud now and at every login
pingu uninstall         # stop pingud and remove the LaunchAgent
```

Run `pingu install` again after moving pingu; it replaces the agent. `pingu uninstall` succeeds even when nothing is installed.

On Linux, the same two commands manage a systemd user unit at `~/.config/systemd/user/pingud.service` (`$XDG_CONFIG_HOME` moves it). The unit is part of `graphical-session.target`, so the daemon starts at every graphical login and stops at logout. `pingu install` enables the unit and restarts it, so running it again replaces a running daemon. systemd restarts the daemon if it crashes. The daemon's stderr goes to the journal: `journalctl --user -u pingud`.

## Linux

On Linux, `pingud` draws the same overlay as on macOS, in both modes and both themes, with GTK 4. It uses gtk4-layer-shell to put the overlay above other windows without taking keyboard focus. Stream mode draws the panel near the top of every screen, and one-line mode draws the bar along the bottom edge, above any panel the desktop reserves there. KDE Plasma, Sway, Hyprland, and other compositors that support the layer-shell protocol work. Clicking the overlay closes it.

GNOME does not support layer-shell, and an X11 session has no compositor to ask. There, `pingud` logs that it has no layer-shell display and runs `notify-send` for each event instead, and the desktop's notification server draws it. Setting `overlay.mode` to `notify` sends events to `notify-send` the same way even when the overlay works. The summary reads like `WAIT pingu: Permission needed`, and the body holds the event's body and source. Session start and end use low urgency, and every other kind uses normal urgency. The notification asks to close after 4 seconds, but some servers ignore that request.

Sounds play through PipeWire's `pw-play`. `sound.names` takes a name from the freedesktop sound theme or an absolute path to a sound file. pingud looks up a name as `sounds/freedesktop/stereo/<name>.oga` (or `.ogg`, or `.wav`) in each directory of `XDG_DATA_DIRS`. By default `task_complete` plays `complete`, `needs_input` `message-new-instant`, `error` `dialog-error`, `job_done` `bell`, and `context_limit` `dialog-warning`.

The package that `nix build` makes wraps `pingud` so that GTK's runtime files, `notify-send`, `pw-play`, and the freedesktop sound theme are always found. Copies of these tools already on your `PATH`, and sound themes already in your `XDG_DATA_DIRS`, take priority.

Wayland does not let a program ask which window has focus, so on Linux pingud asks tmux instead. `pingu hook claude` records the tmux socket and pane it runs in. pingud skips an event, with no overlay and no sound, when a tmux client shows that pane as its active pane and that client's terminal window has focus. tmux knows about terminal focus only when `focus-events` is on and the terminal reports focus changes:

```
set -g focus-events on
```

pingud runs the `tmux` on its `PATH`. Events from outside tmux are always shown.

Clicking the overlay closes it but does not bring the terminal to the front. macOS can do that; Linux cannot yet.

## Claude Code hooks

Add `pingu hook claude` to the hooks in `~/.claude/settings.json`:

```json
{
  "hooks": {
    "Stop": [{ "hooks": [{ "type": "command", "command": "pingu hook claude" }] }],
    "Notification": [{ "hooks": [{ "type": "command", "command": "pingu hook claude" }] }],
    "PermissionRequest": [{ "hooks": [{ "type": "command", "command": "pingu hook claude" }] }],
    "PostToolUseFailure": [{ "hooks": [{ "type": "command", "command": "pingu hook claude" }] }],
    "PreCompact": [{ "hooks": [{ "type": "command", "command": "pingu hook claude" }] }],
    "SessionStart": [{ "hooks": [{ "type": "command", "command": "pingu hook claude" }] }],
    "SessionEnd": [{ "hooks": [{ "type": "command", "command": "pingu hook claude" }] }]
  }
}
```

The hook always exits 0 and never writes to stdout, so it cannot change what Claude does. It never reads or forwards prompt text.

## Sending events

`pingu send` sends one event and returns at once. It exits 0 and prints nothing even when the daemon is not running. A usage error prints usage to stderr and exits 2.

```sh
# Build the event from flags. --source defaults to "cli".
pingu send --event job_done --title "Deploy finished" --project shop --source tskmstr

# --cwd and --tmux-pane fill session.cwd and session.tmux_pane, which tie
# the event to a terminal.
pingu send --event session_end --title "Merged: gh-6" --cwd ~/Worktrees/shop/gh-6 --source tskmstr

# Or pass one JSON event line on stdin.
echo '{"source":"ci","event":"error","title":"Build failed"}' | pingu send -
```

To hook up Claude Code, see [Claude Code hooks](#claude-code-hooks).

You can also write a line straight to the socket, for example with `nc -U`.

### Giving a reason for a session end

When a tool ends a Claude Code session, for example with `tmux kill-session`, Claude sends a `session_end` whose body is a generic reason such as `other`. The tool can show its own reason instead. It sends a `session_end` with its own source and a title that gives the reason, *before* it ends the session, and passes `--cwd` or `--tmux-pane` for that session.

The daemon then drops a `claude` `session_end` for the same terminal that arrives within 10 seconds. When the tool's event has `tmux_pane`, the terminal matches by pane. Otherwise it matches by `cwd`. A dropped event is not written to `events.log` and is not forwarded. When Claude's event arrives first, both events show.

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
| `session` | object | no       | Where the event came from, for click-to-focus and the focus check: `terminal_bundle_id`, `tty`, `cwd`, `tmux_socket`, and `tmux_pane`, each optional. |
| `time`    | string | no       | An ISO 8601 timestamp. The daemon sets it on receipt when it is missing. |

```json
{"source":"claude","event":"needs_input","title":"Permission needed","body":"Bash","project":"pingu","session":{"tty":"/dev/ttys003","cwd":"/Users/me/src/pingu"}}
```

## Files

| Path | Purpose |
|------|---------|
| `~/.local/state/pingu/pingud.sock` | The daemon's socket. `$XDG_STATE_HOME` moves it. `$PINGU_SOCKET` overrides the full path. |
| `~/.local/state/pingu/events.log` | Every delivered event, one JSON line each, next to the socket. At 5 MB it moves to `events.log.1`. |
| `~/.local/state/pingu/pingud.pid` | The running daemon's process ID, next to the socket. `pingu reload` reads it. |
| `~/.local/state/pingu/pingud.log` | The daemon's stderr when launchd runs it. |
| `~/.config/pingu/config.json` | Optional settings, read when the daemon starts and again on `pingu reload`. `$XDG_CONFIG_HOME` moves it. |
| `~/Library/LaunchAgents/dev.jowi.pingud.plist` | The LaunchAgent that `pingu install` writes. |
| `~/.config/systemd/user/pingud.service` | The systemd user unit that `pingu install` writes on Linux. |

The config file is a JSON object. Unknown keys are ignored. A missing file gives the defaults. At startup, an invalid file logs an error and the daemon uses the defaults.

```json
{
  "events": { "session_start": false, "session_end": false },
  "repeat_window_seconds": 3,
  "overlay": { "mode": "stream", "theme": "default" },
  "sound": { "enabled": true, "volume": 0.3, "names": { "error": "Funk", "task_complete": "" } },
  "forward": [
    { "command": "terminal-notifier -message done", "events": ["task_complete"] },
    { "webhook": "https://ntfy.sh/my-topic" }
  ]
}
```

- `events` turns kinds on or off. Kinds that are not listed are on.
- `repeat_window_seconds` (default 3) collapses repeats. Two events repeat when they share a source, kind, project, and terminal (the session tty, or the cwd when there is no tty). The daemon delivers a repeat only after the window has passed.
- `overlay.mode` is `stream` (the default) or `line`. See [Overlay](#overlay). On Linux it can also be `notify`, which sends every event to a desktop notification even when the overlay is available. A mode that this platform cannot draw, such as `notify` on macOS or a name from a newer pingu, logs a warning and uses `stream`, and the rest of the file still loads.
- `overlay.theme` is `default` (the default) or `amber-crt`. See [Overlay](#overlay).
- `sound.enabled` (default true) turns every sound on or off.
- `sound.volume` (default 0.3) runs from 0 to 1.
- `sound.names` picks a sound from `/System/Library/Sounds` for each kind, by name without the extension. An empty name silences that kind. By default `task_complete` plays Glass, `needs_input` Ping, `error` Basso, `job_done` Hero, and `context_limit` Pop. Session start and end are silent. On Linux the names come from the freedesktop sound theme instead; see [Linux](#linux).
- `forward` sends each delivered event somewhere else too. Each entry has either a `command` or a `webhook`, and an optional `events` list that limits it to those kinds. Unknown kind names in `events` are ignored.
  - A `command` runs through `/bin/sh -c` and reads the event as one JSON line, ending in a newline, on stdin. Its stdout is discarded and its stderr goes to the daemon's stderr.
  - A `webhook` gets an HTTP POST with the event JSON as the body and `Content-Type: application/json`. A status outside 200-299 counts as a failure. The URL must be http or https.
  - A command or request that takes longer than 5 seconds fails, and the daemon kills the command. A failure is logged to stderr with the command or URL and the reason, never the event's content. The daemon does not retry it.
  - Each forward handles its events one at a time, in order. A slow forward delays only its own later events, never the socket or other outputs.
  - An invalid entry is skipped with a warning that names its index, and the rest of the config still loads. A `forward` value that is not a list makes the whole file invalid.
- `macos` and `linux` hold settings for one platform, so one file can be shared between machines. Each takes the same keys as the top level. On its own platform the section is merged over the top-level keys, one key at a time, and the other platform's section is ignored. Nested objects such as `overlay` and `sound.names` merge key by key. Any other value, a `forward` list included, replaces the top-level value. In this example the Mac uses one-line mode and Linux uses desktop notifications, and both keep the same theme and sounds:

  ```json
  {
    "overlay": { "mode": "line", "theme": "amber-crt" },
    "linux": { "overlay": { "mode": "notify" } }
  }
  ```

### Reloading the config

`pingu reload` tells the running daemon to read the config file again, so you can try a new mode, theme, or sound without restarting it. It sends `SIGHUP` to the process ID in `pingud.pid`. The next event uses the new settings. The daemon logs the result to its stderr: `pingud.log` on macOS, or `journalctl --user -u pingud` on Linux.

- If the file is invalid, the daemon logs the error and keeps the config it had. It does not fall back to the defaults, as it does at startup.
- `events`, `repeat_window_seconds`, `overlay`, and `sound` take effect at once. Changes to `forward` take effect only after the daemon restarts; the daemon logs a line saying so and keeps the forwards it started with.
- `pingu reload` prints an error and exits 1 when the daemon is not running or cannot be signalled. A daemon started by an older pingu writes no pid file, so `pingu reload` reports that it cannot read the pid. Run `pingu install` once after upgrading to start the new daemon.

```sh
pingu reload
```

## Building

pingu is a Swift package with no package dependencies, built with a Nix flake. Swift comes from Nix, not from Xcode.

```sh
nix develop -c swift build   # debug build
nix develop -c swift test    # run the tests
nix build                    # release build; binaries land in result/bin
```

The flake pins Swift through its own `nixpkgs-swift` input. Everything the build uses today comes from that input, so `nix flake update nixpkgs-swift` moves Swift and the rest of the build together. The main `nixpkgs` input supplies `lib` and the tools the Linux package wraps `pingud` with, so they can move without moving Swift. The flake also patches nixpkgs' swift-testing so its macro plugin loads on macOS releases older than the SDK. On Linux, the dev shell turns off swift-testing's backtrace on throw, which crashes the test runner there. The Linux overlay links GTK 4 and gtk4-layer-shell, which also come from the `nixpkgs-swift` input so they share Swift's glibc. SwiftPM cannot read their compiler and linker flags from nixpkgs' `.pc` files. The dev shell's `swift` wrapper and the package build therefore get the flags from `pkg-config` and pass them with `-Xcc` and `-Xlinker`. A plain `swift build` outside the dev shell fails to find `gtk/gtk.h`. The first build compiles part of the Swift toolchain from source and can take a long time.

The code is split into five modules. `PinguCore` holds everything that builds on both platforms: the event format, the Claude hook mapping, routing, the socket, and the daemon. `PinguOverlay` holds the overlay logic that needs no screen and that both platforms share: line formatting, dimming, theme colors and contrast, and the event stack. `PinguMac` holds the macOS overlay drawing, sounds, click-to-focus, and launchd agent. `PinguLinux` holds the Linux notifications, sounds, systemd unit, and the Pango markup for overlay rows. It uses only Foundation and runs external tools, so it should build on macOS too. `PinguLinuxOverlay` draws the Linux overlay with GTK and builds only on Linux. The logic that needs no screen is unit tested, including the focus decision and the plist. The drawing is checked by eye on both platforms.

## License

MIT. See [LICENSE](LICENSE).
