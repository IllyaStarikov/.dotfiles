# WezTerm Configuration

GPU-accelerated terminal emulator with Lua configuration and built-in multiplexing.

## Features

- **GPU rendering** - WebGpu (Metal) acceleration at 120 FPS
- **Multiplexing** - Built-in splits and tabs
- **Ligatures** - JetBrainsMono's code ligatures, such as `->` and `!=`
- **Dynamic config** - Hot-reload Lua configuration with theme file watching
- **Image support** - Inline image protocol

## Files

```
wezterm.lua           # Main configuration
```

## Configuration

### Font & Appearance

```lua
config.font = jetbrains_mono({ weight = "Regular" })
config.font_size = 18.0
config.window_padding = { left = 8, right = 8, top = 8, bottom = 8 }
```

`jetbrains_mono` adds the shared `font_fallbacks` (symbols, math, emoji) to a style. The bold,
italic and dim styles in `config.font_rules` use it too, because a rule replaces `config.font`.

### Theme

Auto-loads from `~/.config/wezterm/theme.lua` (copied by `switch-theme.sh`).
Falls back to built-in `tokyonight_storm` if theme file is missing or broken.
Synced with system theme switcher.

## Key Bindings

| Key               | Action             |
| ------------------ | ------------------ |
| `Cmd+T`            | New tab            |
| `Cmd+N`            | New window         |
| `Cmd+D`            | Split pane right   |
| `Cmd+Shift+D`      | Split pane down    |
| `Cmd+X`            | Close pane         |
| `Cmd+[/]`          | Previous/Next tab  |
| `Cmd+Alt+H/J/K/L`  | Navigate panes     |
| `Cmd+Shift+H/J/K/L`| Resize panes       |
| `Cmd+K`            | Clear terminal     |
| `Cmd+Shift+S`      | Quick Select       |
| `Cmd+Shift+P`      | Command palette    |
| `Cmd+E`            | Tab navigator      |

## Performance

- WebGpu (Metal) front end at 120 FPS
- 50,000 line scrollback
- Efficient Rust core
- Low latency input

## Integration

- Works with theme switcher (`switch-theme.sh`)
- tmux pass-through keybindings (`Cmd+Shift+[/]`)
- URL highlighting with `Cmd+Click`
- Quick Select for git hashes, IPs, file paths

## Troubleshooting

**Config errors**: `wezterm ls-fonts` prints them without opening a window. After an error
WezTerm uses its defaults, so `wezterm show-keys` does not list the bindings above.

**Is it the config?**: `wezterm -n` starts without one

**Wrong glyph**: `wezterm ls-fonts --text '<glyph>'` shows the font that draws it

**Theme not updating**: Ensure `~/.config/wezterm/theme.lua` exists (run `theme` command)
