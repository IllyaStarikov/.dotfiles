# Theme Switcher

Switches the theme of all terminal applications together. Needs `jq`.

## Features

- **Unified switching** - Change all apps with one command
- **Follows the system on request** - `theme auto` picks the light or dark default from the
  appearance of macOS or GNOME. Nothing runs in the background: when the system changes, run it
  again
- **All or nothing** - A switch that cannot finish leaves every app on the previous theme, and
  two switches at the same time run one after the other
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
theme github dark    # Any theme: family and variant, or github_dark
theme auto           # Light or dark default, like the system
theme --list         # List all available themes
theme --list github  # List variants of a family
theme -v storm       # Print each file written
```

## Files

```
switch-theme.sh         # Main switching script (zsh)
validate-themes.sh      # Checks that every theme is complete and readable: all of
                        #   its files and no others, valid colors, an entry with a
                        #   mode in config/themes.json, and enough contrast
check-contrast.lua      # Minimum contrast of each kind of text, of borders, of the
                        #   selected row and of LSP references, and the light
                        #   palettes that stay below it; run by validate-themes.sh
generate-theme.sh       # Generate configs from templates + colors.json
regenerate-all.sh       # Regenerate all 57 themes; --check lists the ones that
                        #   differ from the generator's output and writes nothing
templates/              # Template files for each app
  starship.toml         #   Uses {{directory_style}} for light/dark.
                        #   vimcmd_symbol is bold yellow (vs green ❯) so
                        #   vi normal mode is visible at a glance.
  colors.sh             #   Sets FOREGROUND, BACKGROUND, CURSOR, COLOR_0-15
  neovim.lua            #   Only groups that Neovim, a syntax file or an installed
                        #   plugin uses. For a new plugin, also add the start of
                        #   its names to PLUGINS in theme_colorscheme_test.zsh.
  tmux.conf, alacritty.toml, kitty.conf, wezterm.lua
                        #   tmux.conf: width-responsive status-right (drops
                        #   cpu/memory/battery on narrow widths, clock always
                        #   shown). Menus and popups look like Neovim's floats.
                        #   After editing thresholds here, run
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

Theme switching copies the configs to these places. It prepares all of them before it replaces
the first one, each in one step:

- `~/.config/alacritty/theme.toml`
- `~/.config/wezterm/theme.lua`
- `~/.config/kitty/theme.conf`
- `~/.config/tmux/theme.conf`
- `~/.config/starship.toml` (whole file — the theme switcher owns it)
- `~/.config/theme/current-theme.sh`

The syntax theme for bat and delta (`BAT_THEME`) is the `bat_theme` of the
variant in `config/themes.json`. Use a name that both `bat --list-themes` and
`delta --list-syntax-themes` print. When the installed bat or delta does not have
it, `BAT_THEME` is `OneHalfDark` or `OneHalfLight` instead, as for a variant without
a `bat_theme`. The versions of Ubuntu 26.04 lack the Catppuccin themes.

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

Open zsh shells load this file again at their next prompt when it has changed. A shell that ran
`theme-local` keeps its own theme until `theme` runs in it.

### Applications

```toml
# Alacritty: ~/.config/alacritty/alacritty.toml
[general]
import = ["~/.config/alacritty/theme.toml"]
```

```bash
# tmux: ~/.tmux.conf
source-file ~/.config/tmux/theme.conf
```

```lua
-- Neovim: ui.lua parses ~/.config/theme/current-theme.sh directly and
-- watches it for changes (no env var needed — long-running nvim sessions
-- pick up switches live)
```

## Flags

| Flag | Description |
|------|-------------|
| (no args) | Interactive picker with live preview; without a terminal or fzf, like `auto` |
| `auto`, `--auto` | Auto-detect from macOS appearance |
| `light`, `dark` | Default light or dark theme (`THEME_LIGHT` and `THEME_DARK` override) |
| `--local THEME` | Session-only theming (terminal OSC + tmux session-local) |
| `--local --tmux THEME` | Only tmux, for this session |
| `--local --terminal THEME` | Only the colors of this terminal |
| `--local --shell THEME` | Only print shell exports to stdout |
| `-l`, `--list [FAMILY]` | List themes, optionally filtered by family |
| `-p`, `--pick` | Force interactive picker |
| `-s`, `--shell THEME` | Short for `--local --shell` |
| `-t`, `--terminal THEME` | Short for `--local --terminal` |
| `--tmux THEME` | Only tmux, for all of its sessions; not saved |
| `-v`, `--verbose` | Print each file written; goes before the other flags |
| `-h`, `--help` | Show help |

Unknown and misplaced options are errors (exit status 2), so `theme day --dry-run` changes nothing.

Escape in the picker brings the theme in use back. Before the first switch there is none, so the
preview then leaves tmux alone and changes only the colors of the terminal or pane.

## Custom Themes

1. Create `family/variant/` directory with `colors.json`
2. Register the variant in `config/themes.json` with its `mode` (`light` or `dark`) and a
   `bat_theme`. `theme` knows only the themes in that file, and the mode decides the colors of
   fzf, bat and the prompt. A new family also needs a `name`. Its `url` is the source of the
   palette, for people to look up; nothing reads it
3. Run `./generate-theme.sh family variant` to generate configs
4. Validate: `./validate-themes.sh`
5. Apply: `theme family_variant`

## Performance

- **< 500ms** switching time
- One `cp` for each file. Locking, logging, renaming and terminal colors need no other program
- Direct `tmux source-file` for reload

## Troubleshooting

**Theme not applying**: Check `cat ~/.config/theme/current-theme.sh`

**Wrong colors**: Verify terminal supports truecolor with `echo $COLORTERM`

**A switch fails or waits**: `tail ~/.cache/theme/theme-switch.log`. When a file of the theme is
missing, `generate-theme.sh family variant` writes it again. The lock file
`theme-switch.lock` next to it always exists. The lock itself ends with the switch that holds it, so
there is nothing to remove.

**Debug mode**: `DEBUG=1 theme storm`
