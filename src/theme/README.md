# Theme Switcher

Synchronized theme switching across all terminal applications with macOS appearance integration.

## Features

- **Unified switching** - Change all apps with one command
- **macOS integration** - Auto-syncs with system dark/light mode
- **Atomic operations** - Crash-proof with file locking
- **57 theme variants** - 17 families including TokyoNight, GitHub, Catppuccin, Dracula, and more
- **Template-based generation** - All theme configs are generated from `colors.json` + templates

## Supported Applications

Alacritty, WezTerm, Kitty, tmux, Starship, Neovim, bat, delta

## Quick Start

```bash
theme                # Interactive picker with live preview
theme day            # Light theme
theme night          # Dark blue theme
theme moon           # Dark purple theme
theme storm          # Balanced dark (default)
theme --list         # List all available themes
theme --list github  # List variants of a family
theme -v storm       # Verbose output
```

## Files

```
switch-theme.sh         # Main switching script (zsh)
validate-themes.sh      # Checks that every theme is complete and readable
check-contrast.lua      # Minimum contrast of each kind of text, and the light
                        #   palettes that stay below it; run by validate-themes.sh
generate-theme.sh       # Generate configs from templates + colors.json
regenerate-all.sh       # Regenerate all 57 themes; --check lists the ones that
                        #   differ from the generator's output and writes nothing
templates/              # Template files for each app
  starship.toml         #   Uses {{directory_style}} for light/dark.
                        #   vicmd_symbol is bold yellow (vs green ❯) so
                        #   vi normal mode is visible at a glance.
  colors.sh             #   Exports FOREGROUND, BACKGROUND, CURSOR, COLOR_0-15
  tmux.conf, alacritty.toml, kitty.conf, wezterm.lua, neovim.lua
                        #   tmux.conf: width-responsive status-right (drops
                        #   cpu/memory/battery on narrow widths, clock always
                        #   shown). After editing thresholds here, run
                        #   regenerate-all.sh. See doc/usage/tools/tmux.md.
tokyonight/storm/       # Each theme directory has:
  colors.json           #   Source of truth for all colors
  alacritty.toml, wezterm.lua, kitty.conf, tmux.conf, starship.toml, colors.sh
```

Note: Neovim colorscheme files are not stored in the variant directory.
`generate-theme.sh` writes them directly into `~/.cache/nvim/colors/<family>_<variant>.lua`,
which is added to Neovim's runtimepath at startup (see `src/neovim/ui.lua`).

The generator replaces each file in one step and only with a complete render, so
a failed run leaves the previous files in place. `THEME_OUT_DIR` sends the
terminal configs to another directory.

## Generated Configs

Theme switching copies configs atomically (not symlinks) to:

- `~/.config/alacritty/theme.toml`
- `~/.config/wezterm/theme.lua`
- `~/.config/kitty/theme.conf`
- `~/.config/tmux/theme.conf`
- `~/.config/starship.toml` (whole file — the theme switcher owns it)
- `~/.config/theme/current-theme.sh`

The syntax theme for bat and delta (`BAT_THEME`) is the `bat_theme` of the
variant in `config/themes.json`. Use a name that both `bat --list-themes` and
`delta --list-syntax-themes` print.

## Integration

### Shell

```bash
# Environment variables available after switching
source ~/.config/theme/current-theme.sh
# MACOS_THEME="tokyonight_storm"
# MACOS_VARIANT="dark"
# BAT_THEME="OneHalfDark"
# FZF_COLOR="dark"
# ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE="fg=#8991b4"   (text color blended into the background)
```

### Applications

```toml
# Alacritty: ~/.config/alacritty/alacritty.toml
import = ["~/.config/alacritty/theme.toml"]
```

```bash
# tmux: ~/.tmux.conf
source-file ~/.config/tmux/theme.conf
```

```lua
-- Neovim: ui.lua parses ~/.config/theme/current-theme.sh directly and
-- re-checks it on FocusGained plus a 2s mtime poll (no env var needed —
-- long-running nvim sessions pick up switches live)
```

## Flags

| Flag | Description |
|------|-------------|
| (no args) | Interactive picker with live preview |
| `auto`, `--auto` | Auto-detect from macOS appearance |
| `light`, `dark` | Default light or dark theme (`THEME_LIGHT` and `THEME_DARK` override) |
| `--local [THEME]` | Session-only theming (terminal OSC + tmux session-local) |
| `-l`, `--list [FAMILY]` | List themes, optionally filtered by family |
| `-p`, `--pick` | Force interactive picker |
| `-s`, `--shell THEME` | Print shell exports to stdout |
| `-t`, `--terminal THEME` | Change only the colors of this terminal |
| `--tmux THEME` | Reload tmux theme only |
| `-v`, `--verbose` | Verbose output (composes with other flags) |
| `-h`, `--help` | Show help |

## Custom Themes

1. Create `family/variant/` directory with `colors.json`
2. Run `./generate-theme.sh family variant` to generate configs
3. Validate: `./validate-themes.sh`
4. Apply: `theme family_variant`

## Performance

- **< 500ms** switching time
- Atomic file operations (cp + mv)
- Direct `tmux source-file` for reload

## Troubleshooting

**Theme not applying**: Check `cat ~/.config/theme/current-theme.sh`

**Wrong colors**: Verify terminal supports truecolor with `echo $COLORTERM`

**Stuck switching**: Remove lock file `rm ~/.cache/theme/theme-switch.lock`

**Debug mode**: `DEBUG=1 theme storm`
