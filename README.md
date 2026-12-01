<p align="center">
  <img src="docs/icon.png" width="128" alt="Shellby icon">
</p>

<h1 align="center">Shellby</h1>

<p align="center"><b>A fast, minimal macOS terminal built on libghostty, designed around projects and Claude Code.</b></p>

Shellby keeps only what I actually used from Warp and adds what I was missing: tabs that organise themselves by project, saved layouts per directory, live Claude Code session status, and your Claude plan usage at a glance. Rendering is done by [Ghostty](https://ghostty.org)'s core (Metal), so it is as fast as Ghostty itself.

> The UI is in Spanish for now.

## Features

- **Tabs grouped by project.** The sidebar groups tabs by the top-level folder under your projects root (e.g. `~/Dev/acme-cloud/*` → *Acme*) and then by git repository. Groups follow your `cd` live (OSC 7 shell integration).
- **Splits.** ⌘D / ⌘⇧D to split, ⌘[ ⌘] or ⌘⌥+arrows to move between panes, ⌘⇧↩ to zoom a pane, drag the dividers to resize, ⌃⌘= to equalise.
- **Quick switcher (⌘P).** Fuzzy search across open tabs, project layouts, git repositories, past Claude Code sessions and actions.
- **Project layouts.** Declare a project once in `~/.config/shellby/projects.toml` and open all its tabs (dev server, tests, `claude`…) in one go.
- **Claude Code sessions.** Every pane shows whether Claude is *working*, *waiting for permission* or *done*, with context usage. Native notifications when a pane you're not looking at needs you. Browse and resume past sessions (`claude --resume`) in one click.
- **Plan usage.** Official 5-hour and weekly limits (from Claude Code's status line), plus estimated cost per day, model and project parsed incrementally from `~/.claude/projects/*.jsonl`.
- **Its own status line.** `shellbyctl hud` replaces your Claude Code status line with a compact one: model, repo and branch, context, 5h/weekly limits and session cost.
- Your Ghostty config (`~/.config/ghostty/config`) applies, plus Shellby-only overrides in `~/.config/shellby/ghostty.conf`.

## Install

Requirements: macOS 14+, Xcode, [Zig](https://ziglang.org) (the version Ghostty pins) and the Metal toolchain.

```sh
brew install zig
xcodebuild -downloadComponent MetalToolchain

git clone https://github.com/pablorod1/shellby && cd shellby
make install    # builds libghostty + Shellby → ~/Applications/Shellby.app, ~/.local/bin/shellbyctl
make claude     # optional: Claude Code hooks + status line (backs up ~/.claude/settings.json)
```

`make claude` merges hooks into your existing settings and keeps a timestamped backup. The hooks exit immediately outside Shellby (they only act when `SHELLBY_TAB_ID` is set). To undo it:

```sh
python3 scripts/install-claude-integration.py ~/.local/bin/shellbyctl --uninstall
```

## Project layouts

```toml
# ~/.config/shellby/projects.toml — reloads on save
[settings]
root = "~/Dev"
group_order = ["Acme", "Personal"]

[groups]                 # top-level folder → group name
"acme-cloud" = "Acme"

[[project]]
name = "Acme API"
group = "Acme"
path = "~/Dev/acme-cloud/api"

[[project.tab]]
title = "dev"
command = "npm run dev"

[[project.tab]]
title = "claude"
command = "claude"
```

Commands are typed into the shell, so the tab stays open when the command exits.

## Shortcuts

| | |
|---|---|
| ⌘T / ⌘W | New tab / close pane (⌥⌘W closes the whole tab) |
| ⌘1…9, ⌘⇧[ ⌘⇧] | Go to tab (sidebar order), previous / next |
| ⌘D / ⌘⇧D | Split right / down |
| ⌘[ ⌘], ⌘⌥ + arrows | Previous / next pane, move by direction |
| ⌘⇧↩, ⌃⌘= | Zoom pane, equalise panes |
| ⌘P | Quick switcher |
| ⌘B | Toggle sidebar |
| ⌘, / ⌥⌘, | Edit projects / Ghostty config |

Most of these come from Ghostty's default keybindings, so you can remap them in your Ghostty config.

## How it works

| Part | What it does |
|---|---|
| `Sources/Shellby/Ghostty` | libghostty runtime and `TerminalSurfaceView` (keyboard, IME, mouse). |
| `Sources/Shellby/App`, `UI` | Window, tabs, split tree, sidebar, quick switcher, notifications. Terminal views are plain AppKit; SwiftUI only draws the sidebar and switcher. |
| `Sources/ShellbyCore` | TOML, grouping, split tree, fuzzy matching, incremental JSONL usage scanner, session index, IPC, status line rendering. Unit tested (`make test`). |
| `Sources/shellbyctl` | `hud` (status line) and `hook <Event>`. They send small datagrams to `~/Library/Application Support/Shellby/s.sock`. |

Nothing leaves your machine: usage, sessions and limits are read from local files written by Claude Code.

## License

MIT. Shellby builds on [Ghostty](https://github.com/ghostty-org/ghostty) (MIT); see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
