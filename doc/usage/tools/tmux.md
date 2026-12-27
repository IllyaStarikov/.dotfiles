# tmux Reference

> **Terminal multiplexer for session management**

## Quick Start

```bash
# Start new session
tmux
tmux new -s project

# Attach to session
tmux attach
tmux a -t project

# List sessions
tmux ls

# Kill session
tmux kill-session -t project
```

## Core Concepts

### Hierarchy

```
Server
└── Session (workspace)
    └── Window (tab)
        └── Pane (split)
```

### Prefix Key

**All commands start with `C-a` (Ctrl+a)**

Changed from default `C-b` for ergonomics.

## Session Management

| Command                     | Action                          |
| --------------------------- | ------------------------------- |
| `tmux new -s name`          | New named session               |
| `tmux a -t name`            | Attach to session               |
| `tmux ls`                   | List sessions                   |
| `tmux kill-session -t name` | Kill session                    |
| `C-a d`                     | Detach from session             |
| `C-a D`                     | Choose another client to detach |
| `C-a s`                     | Choose a session from a tree    |
| `C-a $`                     | Rename session                  |
| `C-a (`                     | Switch to the previous session  |
| `C-a )`                     | Switch to the next session      |

The shell has short names for these:

| You type | It runs              |
| -------- | -------------------- |
| `tm`     | `tmux`               |
| `tma`    | `tmux attach`        |
| `tml`    | `tmux list-sessions` |
| `tmk`    | `tmux kill-session`  |
| `tmn`    | `tmux new-session`   |

## Window Management

| Key       | Action                      |
| --------- | --------------------------- |
| `C-a c`   | New window                  |
| `C-a ,`   | Rename window               |
| `C-a n`   | Next window                 |
| `C-a p`   | Previous window             |
| `C-a 1-9` | Go to the window            |
| `C-a w`   | Choose a window from a tree |
| `C-a &`   | Kill window                 |

## Pane Management

### Creating Panes

| Key      | Action                                 |
| -------- | -------------------------------------- |
| `C-a \|` | Split, side by side                    |
| `C-a -`  | Split, top and bottom                  |
| `C-a !`  | Break the pane out into its own window |
| `C-a x`  | Kill pane                              |

The new pane starts in the directory of the old one.

### Navigation

| Key           | Action                                          |
| ------------- | ----------------------------------------------- |
| `C-a h/j/k/l` | Go to the pane on the left, below, above, right |
| `C-a o`       | Go to the next pane                             |
| `C-a ;`       | Go to the last pane                             |
| `C-a q`       | Display the pane numbers; type one to go there  |

`C-h/j/k/l` without the prefix moves between the splits of Neovim, not between panes.

### Resizing

| Key           | Action             |
| ------------- | ------------------ |
| `C-a H/J/K/L` | Resize by 5        |
| `C-a M-arrow` | Resize by 5        |
| `C-a C-arrow` | Resize by one cell |
| `C-a z`       | Zoom the pane      |

The keys that resize repeat: after `C-a`, press the second one as often as you need.

### Layout

| Key         | Action          |
| ----------- | --------------- |
| `C-a Space` | Next layout     |
| `C-a M-1`   | Even horizontal |
| `C-a M-2`   | Even vertical   |
| `C-a M-3`   | Main horizontal |
| `C-a M-4`   | Main vertical   |
| `C-a M-5`   | Tiled           |

## Copy Mode

### Entering

| Key        | Action                       |
| ---------- | ---------------------------- |
| `C-a [`    | Enter copy mode              |
| `C-a PgUp` | Enter copy mode, one page up |
| `C-a ]`    | Paste what was copied        |

### Navigation (vi-style)

| Key       | Action                                  |
| --------- | --------------------------------------- |
| `h/j/k/l` | Move cursor                             |
| `w/b`     | Next/Previous word                      |
| `0/$`     | Start/End of line                       |
| `g/G`     | Top/Bottom of the history               |
| `C-u/C-d` | Half a page up/down                     |
| `/`       | Search forward                          |
| `?`       | Search backward                         |
| `n/N`     | Search again, or in the other direction |

### Selection

| Key      | Action                    |
| -------- | ------------------------- |
| `v`      | Start selection           |
| `V`      | Select the line           |
| `C-v`    | Toggle a rectangle        |
| `y`      | Copy, and leave copy mode |
| `Enter`  | Copy, and leave copy mode |
| `Escape` | Cancel: leave copy mode   |
| `q`      | Cancel: leave copy mode   |

### Mouse

At the shell and in copy mode, drag to select and copy, **double-click** to copy the word under the
cursor, and **triple-click** to copy the whole line. Programs that handle the mouse themselves, such
as Neovim and lazygit, receive the clicks instead.

Everything lands on the system clipboard, also over SSH.

## Other Keys

| Key     | Action                             |
| ------- | ---------------------------------- |
| `C-a r` | Reload config                      |
| `C-a :` | Command prompt                     |
| `C-a ?` | List keys                          |
| `C-a t` | Clock                              |
| `C-a i` | Display information about the pane |

## Configuration

### Location

| File                        | Contents                                        |
| --------------------------- | ----------------------------------------------- |
| `~/.tmux.conf`              | A link to `src/tmux.conf`                       |
| `~/.config/tmux/theme.conf` | Colors and status line; `theme` writes this one |
| `~/.tmux.conf.local`        | Settings for this machine, if it exists         |

### Key Settings

```conf
# Prefix key
set -g prefix C-a

# Vi mode
setw -g mode-keys vi

# Mouse support
set -g mouse on

# Start windows at 1
set -g base-index 1

# Faster escape
set -s escape-time 0

# Tell Shift+Enter from Enter, and Ctrl+I from Tab
set -s extended-keys on
```

Extended keys go to programs that ask for them, such as Neovim. After a reload of the
configuration, restart the program and attach to the session again.

## Workflows

### Development Setup

```bash
# Create project session
tmux new -s myproject

# Split for editor and terminal
C-a |        # Side by side
C-a l        # Go to the right pane
C-a -        # Top and bottom

# Name windows
C-a c        # New window
C-a ,        # Rename to "server"
```

For a layout that you need often, write a tmuxinator project: `txl` lists them, and `txs name`
starts one.

### Remote Work

```bash
# On the server: start a session
tmux new -s work

# Detach, and log out
C-a d

# Later, log in again and reattach
tmux attach -t work
```

## Advanced Features

### Command Prompt

`C-a :` opens it. Some commands:

```text
:new-window -n logs
:split-window -h
:resize-pane -R 10
:setw synchronize-panes
```

`synchronize-panes` sends what you type to all panes of the window, until you enter it again.

### Scripting

```bash
# Create a layout
tmux new-session -d -s dev
tmux send-keys -t dev "nvim" Enter
tmux split-window -h -t dev
tmux send-keys -t dev "npm run dev" Enter
tmux attach -t dev
```

## Troubleshooting

### Common Issues

| Issue                   | Solution                                                          |
| ----------------------- | ----------------------------------------------------------------- |
| Colors wrong            | `echo $TERM` in a pane should say `tmux-256color`                 |
| Copying does not work   | `C-a r`, then detach and attach: tmux asks the terminal only then |
| A setting has no effect | `tmux show -g` lists the values in use; `C-a r` loads the file    |

### Debug Commands

```bash
# Check server
tmux info

# List all settings
tmux show -g

# Check key bindings
tmux list-keys

# Reload config
tmux source ~/.tmux.conf
```

## Status Line

### Default Info

The status line is at the top:

- Left: Session name, with a moon that is full after the prefix key, and the windows (tabs)
- Right: CPU, memory, battery, clock

### Width-responsive right side

The window tabs have priority. As the terminal narrows, the right-side system
metrics drop in order so the tabs are never squeezed out, and the clock is
always shown (static):

- CPU hidden below `client_width` 135
- Memory hidden below 110
- Battery hidden below 90
- Clock: always shown

These are calibrated so a full-screen window shows everything and a half-width
(~75 col) window collapses to just the clock; re-tune them to your own screen
(`tmux display -p '#{client_width}'`) as needed.

This is implemented with `#{?#{e|>=:#{client_width},N},...,}` conditionals in
`status-right` (see `src/tmux.conf` and `src/theme/templates/tmux.conf`).

Three gotchas the implementation works around:

- Comparisons must use the **`e|` numeric** form (`#{e|>=:...}`). Plain
  `#{>=:...}` compares as **strings**, so `"75" >= "180"` is true (`'7' > '1'`)
  and narrow widths would never drop anything.
- Inside a `#{?...}` conditional, style attributes must be **space-separated**
  (`#[fg=cyan bold]`), not comma-separated — a comma is the conditional's field
  separator.
- The dotfiles path is referenced as the tmux option `#{@dotfiles}`, not a
  literal `${DOTFILES:-~/.dotfiles}`: the shell `}` would prematurely close the
  conditional's braces. `@dotfiles` is set in `src/tmux.conf` (honoring a
  `$DOTFILES` override) and defaulted in each theme's `tmux.conf`.

To re-tune the thresholds, edit the numbers in `src/theme/templates/tmux.conf`
(and `src/tmux.conf`), then run `src/theme/regenerate-all.sh` and re-apply the
theme. Use `tmux display -p '#{client_width}'` to read your current width.

### Customization

```conf
# In ~/.tmux.conf.local
set -g status-right '%H:%M '
```

A theme brings its own status line. After you switch the theme, `C-a r` loads yours again.

---

<p align="center">
  <a href="README.md">← Back to Tools</a>
</p>
