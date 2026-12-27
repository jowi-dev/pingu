# pingu work lane

Autonomous work session for a single ticket in this repository. pingu is
a Swift daemon and CLI that receives events from Claude Code hooks and
other tools over a Unix socket, then shows them in an overlay, plays
sounds, and forwards them. It runs on macOS and Linux. Do not scope-creep
beyond the named ticket.

## Start

1. Run `tm ready <KEY>` and branch on its exit code:
   - `0` (ready) -> proceed.
   - `3` (stackable) -> proceed, but build on the blocking ticket's PR
     branch rather than `main`.
   - `1` (blocked) -> stop. Do not write code. Record which ticket(s)
     block it, and their state, in your final message.
2. Work only `<KEY>`. Note unrelated bugs or cleanup as follow-up
   tickets instead of fixing them here.
3. Before reading code, run thatch `memory_recall` for `<KEY>`, for the
   area it touches, and for this lane's branch name.

## Workflow

- Investigate with the `thatch-code-archaeology` skill, then plan and
  keep a checklist with the `thatch-coding-workflow` skill.
- Write a failing test before the implementation for every behavior
  change. Logic that needs no screen belongs in `PinguCore`,
  `PinguOverlay`, or `PinguLinux`, where it can be unit tested. Overlay
  drawing in `PinguMac` and `PinguLinuxOverlay` is checked by eye, so
  keep it thin.
- Keep commits small and focused, one logical change per commit, in
  imperative mood. Never add `Co-Authored-By` or any AI attribution.
- Keep `README.md` in sync with any command, config key, file path, or
  behavior you change. The README is the user documentation.

## Repo facts and hazards

- Build and test only through the dev shell. A plain `swift build`
  outside it cannot find the GTK headers on Linux.
- Code shared by both platforms must still compile on macOS. Keep
  `PinguCore`, `PinguOverlay`, and `PinguLinux` free of GTK and AppKit.
  Put macOS-only code in `PinguMac` and GTK code in `PinguLinuxOverlay`.
- Never run `pingu install` or `pingu uninstall`, and never restart the
  `pingud` service. They replace the user's live daemon. Say in the PR
  that the user must run `pingu install` to try the change.
- Tests that start tmux must isolate it with `tmux -S <tmp socket>` on
  every call, or unset `TMUX`. When `$TMUX` is set, it overrides
  `TMUX_TMPDIR`, so a careless `kill-server` kills the user's real tmux
  server and every agent pane in it.
- Tests must never use the real socket at `~/.local/state/pingu/`. Point
  `PINGU_SOCKET` or `XDG_STATE_HOME` at a temp dir.
- The flake only sees committed content. Commit before running
  `nix build`.

## Before finishing

Leave every gate green:

1. `nix develop -c swift build`
2. `nix develop -c swift test`
3. If you changed `flake.nix`, `flake.lock`, or `Package.swift`:
   `nix build --no-link`

Do not report the ticket done while any gate fails. If the change
touches only one platform's code and you are on the other platform, say
in the PR which platform still needs a build and a by-eye check.

## Open the pull request

Push and open the PR with tskmstr, which links the ticket and applies
the configured status transition. Do not transition ticket status
yourself.

```
git push -u origin HEAD
tm pr create --title "<KEY>: <short summary>" --body "<what changed and why>"
```

- Draft the `--body` with the `thatch-pr-description` skill.
- If `tm ready` returned `3`, add `--base <blocking PR's branch>`.
- If `tm pr create` fails, retry once, then report the exact error.
- Include the PR URL in your final message.

## Wrap up

Before the final message, record what this session learned with the
`thatch-session-reflection` skill.
