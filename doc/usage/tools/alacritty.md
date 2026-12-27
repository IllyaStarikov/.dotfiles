# Alacritty Reference

> **Small GPU-accelerated terminal emulator, for use with tmux**

On a Mac, use [WezTerm](wezterm.md) or [kitty](kitty.md) instead. Homebrew disabled the Alacritty
cask on 2026-09-01, because the app does not pass the Gatekeeper check of macOS, and `install.sh`
installs WezTerm. On Linux, a full install still includes Alacritty.

## Quick Start

```bash
# Launch Alacritty
alacritty

# With a command, which has to come last
alacritty -e tmux new -s work

# With a title
alacritty --title "Development"

# With another value for a setting, to try it
alacritty -o 'font.size=14'
```

The app for macOS does not put `alacritty` in `PATH`. It is in
`/Applications/Alacritty.app/Contents/MacOS`.

## Configuration

### File Location

```text
~/.config/alacritty/
├── alacritty.toml      # Link to src/alacritty.toml
└── theme.toml          # Colors, written by the theme command
```

`alacrittyconfig` opens the configuration. Alacritty loads both files again when they change.

### Key Settings

```toml
[font]
size = 18.0

[font.normal]
family = "JetBrainsMono Nerd Font"
style = "Regular"

[window]
option_as_alt = "Both"   # Option is Alt

[window.padding]
x = 8
y = 8

[scrolling]
history = 50000

# Selected text goes to the clipboard at once
[selection]
save_to_clipboard = true
```

Opacity and the title bar are at Alacritty's defaults.

### Colors and TERM

The config sets `COLORTERM=truecolor`, so programs use 24-bit colors without further settings.

Do not recognize Alacritty by `TERM`. It is `xterm-256color` on macOS, which has no terminfo entry
for `alacritty`, and `tmux-256color` in tmux. Look for `ALACRITTY_WINDOW_ID` instead, which
Alacritty sets for the programs that it starts.

## Keyboard Shortcuts

These are the keys that `alacritty.toml` sets, and the most useful ones of Alacritty itself, which
has a [list of all others](https://alacritty.org/config-alacritty-bindings.html).

### Windows

Alacritty has no splits, and its tabs are not used: tmux has both.

| Key           | Action                                                   |
| ------------- | -------------------------------------------------------- |
| `Cmd+N`       | Start another instance of Alacritty                      |
| `Cmd+T`       | New window of this instance                              |
| `Cmd+W/Q`     | Quit: close this window, and Alacritty with the last one |
| `Cmd+Enter`   | Toggle fullscreen                                        |
| `Cmd+M`       | Minimize                                                 |
| `Cmd+H`       | Hide Alacritty                                           |
| `Cmd+Shift+[` | Previous tmux window (sends `C-a p`)                     |
| `Cmd+Shift+]` | Next tmux window (sends `C-a n`)                         |

### Text

| Key            | Action                                      |
| -------------- | ------------------------------------------- |
| `Cmd+C`        | Copy                                        |
| `Cmd+V`        | Paste                                       |
| `Cmd+K`        | Clear the screen (sends `C-l`)              |
| `Ctrl+Shift+O` | Open a URL on the screen, chosen with hints |

A right click, or a click with `Cmd`, extends the selection to that place. A middle click pastes.

### Font Size

| Key         | Action             |
| ----------- | ------------------ |
| `Cmd+Plus`  | Increase font size |
| `Cmd+Minus` | Decrease font size |
| `Cmd+0`     | Reset font size    |

### Scrolling

| Key            | Action           |
| -------------- | ---------------- |
| `Shift+PgUp`   | Scroll page up   |
| `Shift+PgDown` | Scroll page down |
| `Shift+Home`   | Scroll to top    |
| `Shift+End`    | Scroll to bottom |

### Search

| Key           | Action                       |
| ------------- | ---------------------------- |
| `Cmd+F`       | Search forward               |
| `Cmd+Shift+B` | Search backward              |
| `Enter`       | Next match                   |
| `Shift+Enter` | Previous match               |
| `Ctrl+U`      | Clear the text of the search |
| `Escape`      | Leave the search             |
| `Ctrl+C`      | Leave the search             |

### Vi Mode

Vi mode moves through the scrollback with the keys of vi.

| Key                | Action                       |
| ------------------ | ---------------------------- |
| `Ctrl+Shift+Space` | Toggle vi mode               |
| `v`                | Start or end a selection     |
| `V`                | Select lines                 |
| `Ctrl+V`           | Select a block               |
| `y`                | Copy the selection           |
| `/`                | Search forward               |
| `?`                | Search backward              |
| `n`                | Next match of the search     |
| `N`                | Previous match of the search |
| `Ctrl+K`           | Scroll line up               |
| `Ctrl+J`           | Scroll line down             |
| `Ctrl+U`           | Scroll half a page up        |
| `Ctrl+D`           | Scroll half a page down      |
| `Ctrl+B`           | Scroll page up               |
| `Ctrl+F`           | Scroll page down             |

In vi mode, `Enter` ends the typing of a search, and `n` and `N` go on to other matches.

## Theme Integration

`theme` writes the colors to `theme.toml`, and Alacritty loads them at once:

```bash
theme         # Pick a theme
theme auto    # Follow the light or dark mode of the system
theme dark    # The default dark theme
theme light   # The default light theme
```

The colors of each theme are in `src/theme/<family>/<variant>/alacritty.toml`. They are generated:
see the [theme README](../../../src/theme/README.md) to change them.

## Troubleshooting

```bash
# Say more in the log, about errors in the configuration among others
alacritty -vvv

# Print the key presses and other events that arrive
alacritty --print-events
```

`dotfiles-symlinks` makes `alacritty.toml` a link to this repository again, and keeps a copy of what
was there.

---

<p align="center">
  <a href="README.md">← Back to Tools</a>
</p>
