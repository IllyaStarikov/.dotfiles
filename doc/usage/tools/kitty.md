# Kitty Reference

> **GPU-accelerated terminal emulator with ligatures and image support**

## Quick Start

```bash
# Launch kitty
kitty

# With a command
kitty tmux new -s work

# One process for all OS windows: start every kitty with this option
kitty --single-instance

# With the defaults of kitty instead of this configuration
kitty --config NONE
```

## Features

- **GPU rendering** - OpenGL acceleration
- **Ligatures** - Full programming font support
- **Images** - kitty's own graphics protocol (`kitten icat`)
- **Tabs/Layouts** - Tabs, and windows side by side in them
- **Remote control** - Scriptable via `kitten @`

## Configuration

### File Location

`~/.config/kitty` is a symlink to `src/kitty`:

```
~/.config/kitty/
├── kitty.conf          # Main configuration
└── theme.conf          # Current theme, written by `theme` and not tracked
```

### Key Settings

```conf
font_family JetBrains Mono
font_size 18.0
window_padding_width 8
macos_option_as_alt yes

# Tab bar
tab_bar_edge top
tab_bar_style powerline

scrollback_lines 50000
enable_audio_bell no

# Selected text goes to the clipboard at once
copy_on_select clipboard
```

Opacity, ligatures and the title bar are at kitty's defaults.

## Keyboard Shortcuts

`clear_all_shortcuts` removes the shortcuts that kitty comes with, so only those in `kitty.conf`
work.

### OS Windows

| Key         | Action            |
| ----------- | ----------------- |
| `Cmd+N`     | New OS window     |
| `Cmd+Enter` | Toggle fullscreen |
| `Cmd+M`     | Minimize          |
| `Cmd+H`     | Hide kitty        |
| `Cmd+Q`     | Quit              |

### Tabs

| Key       | Action                            |
| --------- | --------------------------------- |
| `Cmd+T`   | New tab                           |
| `Cmd+W`   | Close tab, with all windows in it |
| `Cmd+[`   | Previous tab                      |
| `Cmd+]`   | Next tab                          |
| `Cmd+1-8` | Go to tab 1-8                     |
| `Cmd+9`   | Go to the last tab                |

### Windows in a Tab

| Key               | Action                                            |
| ----------------- | ------------------------------------------------- |
| `Cmd+D`           | Split side by side (`vsplit`)                     |
| `Cmd+Shift+D`     | Split top and bottom (`hsplit`)                   |
| `Cmd+X`           | Close window                                      |
| `Cmd+Alt+H/J/K/L` | Go to the window on the left, below, above, right |
| `Cmd+Shift+H/L`   | Resize the window: narrower, wider                |
| `Cmd+Shift+J/K`   | Resize the window: taller, shorter                |
| `Cmd+L`           | Next layout                                       |

### Text

| Key                     | Action                                               |
| ----------------------- | ---------------------------------------------------- |
| `Cmd+C`                 | Copy                                                 |
| `Cmd+V`                 | Paste                                                |
| `Ctrl+Shift+C`          | Copy (Linux, which has no Cmd key)                   |
| `Ctrl+Shift+V`          | Paste (Linux)                                        |
| `Cmd+F`                 | Search the scrollback                                |
| `Cmd+K`                 | Clear the terminal and its scrollback                |
| `Cmd+Shift+G`           | Show the output of the last command                  |
| `Cmd+Shift+E`           | Open a URL on the screen, chosen with hints          |
| `Cmd+Shift+P > F/H/L/W` | Insert a path, hash, line or word, chosen with hints |

### Font Size

| Key         | Action             |
| ----------- | ------------------ |
| `Cmd+Plus`  | Increase font size |
| `Cmd+Minus` | Decrease font size |
| `Cmd+0`     | Reset font size    |

### Scrolling

| Key           | Action           |
| ------------- | ---------------- |
| `Cmd+Up`      | Scroll line up   |
| `Cmd+Down`    | Scroll line down |
| `Cmd+PgUp`    | Scroll page up   |
| `Cmd+PgDown`  | Scroll page down |
| `Cmd+Shift+U` | Scroll page up   |
| `Cmd+Shift+F` | Scroll page down |
| `Cmd+Home`    | Scroll to top    |
| `Cmd+End`     | Scroll to bottom |

Add your own with `map` lines in `src/kitty/kitty.conf`, for example:

```conf
map cmd+g send_text all lazygit\n
```

## Layouts

```conf
enabled_layouts splits,*
```

A new tab starts in the first layout, `splits`. `*` stands for all other layouts, which `Cmd+L`
goes through. Only `splits` puts a new window where `Cmd+D` and `Cmd+Shift+D` ask for it.

| Layout                   | Description                                  |
| ------------------------ | -------------------------------------------- |
| `splits`                 | Windows split one by one                     |
| `tall`, `fat`            | One main window, the rest beside or below it |
| `grid`                   | Windows in a grid                            |
| `horizontal`, `vertical` | All windows in a row, or in a column         |
| `stack`                  | One window at a time, at full size           |

## Theme Integration

`theme` writes the colors to `theme.conf`, which `kitty.conf` includes:

```bash
theme         # Pick a theme
theme auto    # Follow the light or dark mode of the system
theme dark    # The default dark theme
theme light   # The default light theme
```

The colors of each theme are in `src/theme/<family>/<variant>/kitty.conf`. They are generated: see
the [theme README](../../../src/theme/README.md) to change them.

## Images

```bash
kitten icat image.png

# At the left, and enlarged to the width of the window
kitten icat --align left --scale-up image.png
```

## Remote Control

`kitty.conf` accepts commands over a socket only, not from programs that write to the terminal:

```conf
allow_remote_control socket-only
listen_on unix:/tmp/kitty
```

kitty adds its process ID to the name, as in `/tmp/kitty-12345`. In a kitty window `kitten @` finds
the socket itself, and elsewhere it needs `--to unix:/tmp/kitty-12345`.

```bash
# Type into the active window
kitten @ send-text "ls -la\n"

# Open a tab
kitten @ launch --type=tab

# Go to a window
kitten @ focus-window --match title:vim
```

## Troubleshooting

| Issue              | Solution                                     |
| ------------------ | -------------------------------------------- |
| Ligatures missing  | Use a font that has them                     |
| Theme not updating | Run `theme` again                            |
| Keys not working   | Press them in `kitty --debug-keyboard`       |
| Rendering problems | Look for errors in `kitty --debug-rendering` |

```bash
# In a kitty window: show the configuration that this kitty is running with
kitten @ action debug_config

# See whether a problem is still there with kitty's defaults
kitty --config NONE
```

---

<p align="center">
  <a href="README.md">← Back to Tools</a>
</p>
