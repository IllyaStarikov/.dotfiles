# WezTerm Reference

> **GPU-accelerated terminal emulator with Lua configuration**

## Quick Start

```bash
# Launch WezTerm
wezterm

# Open a window in a WezTerm that runs, or start it
wezterm start

# Log in to another computer over SSH, in a new window
wezterm ssh user@server.example
```

## Features

- **GPU rendering** - WebGpu, which is Metal on macOS
- **Multiplexing** - Built-in splits and tabs (no tmux needed)
- **Ligatures** - Full programming font support
- **Dynamic config** - Reloads the configuration and the theme when a file changes
- **Image support** - `wezterm imgcat` shows a picture in the terminal

## Configuration

### File Location

`~/.config/wezterm` is a link to `src/wezterm`:

```text
~/.config/wezterm/
├── wezterm.lua           # Main configuration
└── theme.lua             # Colors, written by the theme command
```

### Key Settings

The font is JetBrainsMono Nerd Font, with other fonts for the symbols and emoji that it lacks.

```lua
config.font_size = 18.0

-- Window
config.window_decorations = "RESIZE"
config.window_padding = {
  left = 8,
  right = 8,
  top = 8,
  bottom = 8,
}

-- Tab bar
config.hide_tab_bar_if_only_one_tab = true

-- Rendering
config.front_end = "WebGpu"
config.max_fps = 120

-- History
config.scrollback_lines = 50000
```

## Keyboard Shortcuts

`Cmd+Shift+P` opens the command palette, where you can look for all others.

### Window Management

| Key         | Action               |
| ----------- | -------------------- |
| `Cmd+N`     | New window           |
| `Cmd+Enter` | Toggle fullscreen    |
| `Cmd+M`     | Hide the window      |
| `Cmd+H`     | Hide the application |
| `Cmd+Q`     | Quit                 |

### Tab Management

| Key           | Action                               |
| ------------- | ------------------------------------ |
| `Cmd+T`       | New tab                              |
| `Cmd+W`       | Close tab, with all panes in it      |
| `Cmd+[`       | Previous tab                         |
| `Cmd+]`       | Next tab                             |
| `Cmd+1-8`     | Go to tab 1-8                        |
| `Cmd+9`       | Go to the last tab                   |
| `Cmd+E`       | Show the tab navigator               |
| `Cmd+Shift+[` | Previous tmux window (sends `C-a p`) |
| `Cmd+Shift+]` | Next tmux window (sends `C-a n`)     |

### Pane Management

| Key                 | Action                                          |
| ------------------- | ----------------------------------------------- |
| `Cmd+D`             | Split side by side                              |
| `Cmd+Shift+D`       | Split top and bottom                            |
| `Cmd+X`             | Close pane                                      |
| `Cmd+Alt+H/J/K/L`   | Go to the pane on the left, below, above, right |
| `Cmd+Shift+H/J/K/L` | Resize the pane                                 |

### Text Operations

| Key                | Action                                                      |
| ------------------ | ----------------------------------------------------------- |
| `Cmd+C`            | Copy                                                        |
| `Cmd+V`            | Paste                                                       |
| `Cmd+F`            | Search                                                      |
| `Cmd+K`            | Clear the screen (sends `C-l`)                              |
| `Ctrl+Shift+Space` | Copy mode: select with the keys of vi                       |
| `Cmd+Shift+S`      | Quick select: pick a path, hash or IP address on the screen |
| `Cmd+Shift+.`      | Select a character or emoji by its name                     |

### Font Size

| Key     | Action             |
| ------- | ------------------ |
| `Cmd++` | Increase font size |
| `Cmd+-` | Decrease font size |
| `Cmd+0` | Reset font size    |

### Changing a Key

Add it to the list `config.keys` in `wezterm.lua`:

```lua
config.keys = {
  -- Type a command and run it
  { key = "g", mods = "CMD", action = wezterm.action.SendString("lazygit\n") },
}
```

## Theme Integration

`theme` writes the colors to `theme.lua`, and WezTerm loads them at once. Without that file it uses
its own `tokyonight_storm`.

```bash
# Manual theme switch
theme         # Pick a theme
theme auto    # Follow the light or dark mode of the system
theme dark    # The default dark theme
theme light   # The default light theme
```

## SSH Integration

`wezterm ssh user@server.example` starts a shell on the other computer. A domain keeps its tabs open
there, also when you disconnect. The other computer needs WezTerm too:

```lua
config.ssh_domains = {
  {
    name = "server",
    remote_address = "server.example",
    username = "user",
  },
}
```

```bash
wezterm connect server
```

## Troubleshooting

### Common Issues

| Issue              | Solution                                                        |
| ------------------ | --------------------------------------------------------------- |
| Config errors      | `wezterm ls-fonts` prints them without opening a window         |
| Keys do nothing    | After an error in the config, WezTerm uses only its own keys    |
| Font not rendering | `wezterm ls-fonts --text='->'` names the font of each character |
| Theme not updating | Run `theme` again, which writes `theme.lua`                     |

### Debug Mode

```bash
# Start without the configuration, to see whether it is the cause
wezterm -n start

# List the shortcuts in use
wezterm show-keys

# Verbose logging
WEZTERM_LOG=debug wezterm
```

`Ctrl+Shift+L` shows the log of a running WezTerm.

### Reset Configuration

`dotfiles-symlinks` makes `~/.config/wezterm` a link to this repository again, and keeps a copy of
what was there.

---

<p align="center">
  <a href="README.md">← Back to Tools</a>
</p>
