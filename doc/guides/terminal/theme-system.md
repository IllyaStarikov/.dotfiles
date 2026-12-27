# Theme System

> **One command changes the colors of the terminals, tmux, the prompt and Neovim together**

Nothing runs in the background. When the system changes between light and dark, run `theme auto`.

The scripts are in `src/theme`. [Their README](../../../src/theme/README.md) lists every option and
file.

## Switching Themes

```bash
theme                    # Pick a theme from a list that previews its colors
theme auto               # The light or dark default, like the system
theme light              # The light default
theme dark               # The dark default
theme storm              # A theme by its short name
theme catppuccin mocha   # A family and a variant
theme --list             # All themes and short names
theme --list github      # The variants of one family
```

`theme auto` asks macOS or GNOME. Without either it takes the dark default. In a script, where there
is no terminal to show the list on, `theme` alone does the same as `theme auto`.

To change only the place where you are:

```bash
theme --local day        # The colors of this terminal and of this tmux session
theme-local day          # bat, delta, fzf and the suggestions in this shell
```

In Neovim, `:Theme github_dark` changes only that Neovim, until the next switch. `:ReloadTheme` goes
back to the theme of the other applications.

## Default Themes

| Mode  | Theme              |
| ----- | ------------------ |
| Light | `tokyonight_day`   |
| Dark  | `tokyonight_storm` |

These are the `defaults` in `config/themes.json`. To use others on one machine, set them in
`~/.zshrc.local`:

```bash
export THEME_LIGHT="catppuccin_latte"
export THEME_DARK="tokyonight_moon"
```

They apply to `theme light`, `theme dark` and `theme auto`.

## What a Switch Changes

| File                               | Read by                                                 |
| ---------------------------------- | ------------------------------------------------------- |
| `~/.config/alacritty/theme.toml`   | Alacritty                                               |
| `~/.config/wezterm/theme.lua`      | WezTerm                                                 |
| `~/.config/kitty/theme.conf`       | kitty                                                   |
| `~/.config/tmux/theme.conf`        | tmux                                                    |
| `~/.config/starship.toml`          | Starship                                                |
| `~/.config/theme/current-theme.sh` | Neovim, and zsh for bat, delta, fzf and the suggestions |

Open windows follow at once, and an open shell at its next prompt.

A switch replaces these files as a whole, so do not edit them. It prepares all of them first: one
that cannot finish leaves everything on the previous theme. Two switches at the same time run one
after the other.

## Adding a Theme

A theme is a family and a variant, with `_` between them. The name of a family has no `_` itself.

1. Add the variant to `families` in `config/themes.json`. The picker, `theme --list` and the
   completion show only what is in that file. `mode` decides the colors of fzf and of the prompt.
   `bat_theme` is for bat and delta: use a name that both `bat --list-themes` and
   `delta --list-syntax-themes` print.

   ```json
   "mine": {
     "name": "Mine",
     "variants": {
       "dusk": { "mode": "dark", "bat_theme": "OneHalfDark" }
     }
   }
   ```

2. Copy the colors of a similar theme, and edit the copy:

   ```bash
   cd ~/.dotfiles/src/theme
   mkdir -p mine/dusk
   cp tokyonight/storm/colors.json mine/dusk/
   ```

3. Generate the files for the applications, check them and switch:

   ```bash
   ./generate-theme.sh mine dusk
   ./validate-themes.sh
   theme mine dusk
   ```

   `validate-themes.sh` needs `jq`. It reports missing, empty and unknown files, colors that are
   missing or invalid, a theme that is not in `config/themes.json` or has no valid `mode` there
   and, when `nvim` is installed, text with too little contrast. `check-contrast.lua` has the
   limits.

## Adding an Application

The application has to load its colors from a file of its own, next to its normal config. Never let
the switcher write the main config of an application: it replaces the whole file.

1. Add a template to `templates/`. Its colors are names from `colors.json` in double braces, as in
   the other templates.
2. Add its name to the list in `generate-theme.sh`, to `GENERATED_FILES` in `regenerate-all.sh` and
   to `THEME_FILES` in `validate-themes.sh`.
3. In `switch-theme.sh`, add the file and its destination to `THEME_FILES`, and the directory of the
   destination to the `mkdir` in `main`.
4. Run `regenerate-all.sh`, which writes the file for every theme.

## Troubleshooting

| Problem                              | What to do                                 |
| ------------------------------------ | ------------------------------------------ |
| An application has the old colors    | Switch to the same theme again             |
| Only Neovim has other colors         | `:ReloadTheme`                             |
| Colors look coarse or wrong          | `echo $COLORTERM` should print `truecolor` |
| The theme does not follow the system | `theme auto`, after each change            |

```bash
cat ~/.config/theme/current-theme.sh       # The theme that is set
tail ~/.cache/theme/theme-switch.log       # What the last switches did
theme --verbose storm                      # Print every file that is written
DEBUG=1 theme storm                        # Print how the name is resolved
```

The lock file, `~/.cache/theme/theme-switch.lock`, always exists. The lock ends with the switch that
holds it, so there is nothing to remove.

---

<p align="center">
  <a href="README.md">← Back to Terminal Guides</a>
</p>
