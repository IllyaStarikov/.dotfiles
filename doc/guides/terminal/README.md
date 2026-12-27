# Terminal Configuration Guides

> **What the terminal emulators have in common, and how their colors and the shell are set up**

## Available Guides

- **[Theme System](theme-system.md)** - One command for the colors of all terminals, tmux, the
  prompt and Neovim
- **[Zinit Setup](zinit-setup.md)** - Fast Zsh plugin manager configuration

## Terminal Emulators

This setup configures three GPU-accelerated terminals. The
[comparison](../../usage/tools/README.md#terminal-tools) shows what each can do and which ones
`install.sh` installs.

| Terminal                                    | Config                               |
| ------------------------------------------- | ------------------------------------ |
| [WezTerm](../../usage/tools/wezterm.md)     | `~/.config/wezterm/wezterm.lua`      |
| [kitty](../../usage/tools/kitty.md)         | `~/.config/kitty/kitty.conf`         |
| [Alacritty](../../usage/tools/alacritty.md) | `~/.config/alacritty/alacritty.toml` |

## Themes

```bash
theme         # Pick a theme
theme auto    # Follow the light or dark mode of the system
theme dark    # The default dark theme
theme light   # The default light theme
```

This changes all three terminals, also the windows that are open. The themes do not follow the
system by themselves. See the [theme guide](theme-system.md).

## Shared Settings

`config/standards.json` lists these values. Each terminal has its own name for them:

| Setting    | Value                   | WezTerm                   | kitty              | Alacritty            |
| ---------- | ----------------------- | ------------------------- | ------------------ | -------------------- |
| Font       | JetBrainsMono Nerd Font | `config.font`             | `symbol_map`       | `font.normal.family` |
| Font size  | 18                      | `config.font_size`        | `font_size`        | `font.size`          |
| Scrollback | 50000                   | `config.scrollback_lines` | `scrollback_lines` | `scrolling.history`  |

kitty takes only the icons from the Nerd Font, and the text from JetBrains Mono (`font_family`).
Inside tmux, `history-limit` in `src/tmux.conf` sets the scrollback. It is 50000 too.

## Shared Shortcuts

| Action               | WezTerm and kitty | Alacritty   |
| -------------------- | ----------------- | ----------- |
| New window           | `Cmd+N`           | `Cmd+N`     |
| New tab              | `Cmd+T`           |             |
| Close tab            | `Cmd+W`           |             |
| Previous tab         | `Cmd+[`           |             |
| Next tab             | `Cmd+]`           |             |
| Split side by side   | `Cmd+D`           |             |
| Split top and bottom | `Cmd+Shift+D`     |             |
| Close split          | `Cmd+X`           |             |
| Larger font          | `Cmd++`           | `Cmd++`     |
| Smaller font         | `Cmd+-`           | `Cmd+-`     |
| Fullscreen           | `Cmd+Enter`       | `Cmd+Enter` |

Use tmux for tabs and splits in Alacritty. There, `Cmd+T` opens another window and `Cmd+W` closes
the one you are in.

## tmux

`tmux-auto` attaches to a tmux session with the name of the current repository or directory, and
creates it when there is none. See the [tmux page](../../usage/tools/tmux.md).

## Troubleshooting

| Problem            | What to do                                                |
| ------------------ | --------------------------------------------------------- |
| Colors wrong       | `echo $COLORTERM` should print `truecolor`                |
| Icons missing      | Install JetBrainsMono Nerd Font, and restart the terminal |
| Theme not updating | Switch to the same theme again                            |

```bash
# Four Nerd Font icons
echo "\ue0b0 \ue0b2 \uf113 \uf1d3"

# A smooth gradient. Visible steps mean that something limits it to 256 colors.
awk 'BEGIN {
  for (i = 0; i < 76; i++) printf "\033[48;2;%d;%d;%dm ", 255 - i * 3, 80, i * 3
  print "\033[0m"
}'
```

---

<p align="center">
  <a href="../README.md">← Back to Guides</a>
</p>
