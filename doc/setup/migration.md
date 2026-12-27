# Migration Guide

> **What replaces what, when you come from another terminal or editor**

## Coming from the macOS Terminal

| Before       | Now                                                                   |
| ------------ | --------------------------------------------------------------------- |
| Terminal     | [WezTerm](../usage/tools/wezterm.md), which the setup installs        |
| Plain Zsh    | Zsh with completions, suggestions and colors, and the Starship prompt |
| `nano`, `vi` | [Neovim](../usage/tools/neovim.md), which `vi` opens too              |

- [kitty](../usage/tools/kitty.md) and [Alacritty](../usage/tools/alacritty.md) are configured as
  well, if you install them.
- `Cmd+C`, `Cmd+V`, `Cmd+N` and `Cmd+T` work as before. Alacritty has no tabs: there, `Cmd+T` opens
  a window.
- Settings are files and not a window. `weztermconfig`, `zshconfig` and `tmuxconfig` open them.
- The setup moved your old `~/.zshrc` to `~/.dotfiles.backups/<timestamp>/`. Copy the settings that
  you want to keep from there to `~/.zshrc.local`.
- Zsh does not read `~/.bash_profile`. Variables and aliases from it work in `~/.zshrc.local`, but
  not everything else does, so do not copy the whole file.

## Coming from iTerm2

| iTerm2                      | Here                                                      |
| --------------------------- | --------------------------------------------------------- |
| Color presets               | `theme`, which shows a list of all themes                 |
| `Cmd+D` and `Cmd+Shift+D`   | The same keys split a pane in WezTerm and kitty           |
| Panes that survive a window | tmux: `C-a \|` and `C-a -` split, `tmux attach` goes back |

To keep colors of your own,
[make a theme from them](../guides/terminal/theme-system.md#adding-a-theme).

## Coming from VS Code

`<leader>` is the space bar.

| For                         | VS Code        | Neovim                          |
| --------------------------- | -------------- | ------------------------------- |
| File explorer               | `Cmd+Shift+E`  | `<leader>oe` or `-`             |
| Find a file                 | `Cmd+P`        | `<leader>ff`                    |
| Search in all files (grep)  | `Cmd+Shift+F`  | `<leader>fg`                    |
| Command palette             | `Cmd+Shift+P`  | `<leader>fc`                    |
| Go to the definition        | `F12`          | `gd`                            |
| Find references             | `Shift+F12`    | `gr`                            |
| Rename a symbol             | `F2`           | `F2`                            |
| Comment                     | `Cmd+/`        | `gcc`, or `gc` with a selection |
| Terminal                    | `` Ctrl+` ``   | `<leader>ot`                    |
| Git                         | `Ctrl+Shift+G` | `<leader>gg` (Lazygit)          |
| Breakpoint                  | `F9`           | `<leader>db`                    |
| Start or continue debugging | `F5`           | `<leader>dc`                    |

[Neovim Keybindings](../usage/keybindings/neovim.md) has all keys, and `<leader>fk` searches them.

Extensions are plugins. `:Lazy` shows the installed ones, and a new one goes into
`src/neovim/plugins.lua`, as [Adding a Plugin](../guides/editor/neovim-config.md#a-plugin) shows.

## Coming from Vim or MacVim

| Vim                | Here                                                    |
| ------------------ | ------------------------------------------------------- |
| Vundle, Pathogen   | lazy.nvim                                               |
| NERDTree           | The explorer of snacks.nvim                             |
| CtrlP              | telescope.nvim                                          |
| Airline            | lualine.nvim and bufferline.nvim                        |
| Fugitive           | vim-fugitive, and gitsigns.nvim for single hunks        |
| CoC, YouCompleteMe | Neovim's own client for language servers, and blink.cmp |

Neovim does not read `~/.vimrc`. Its configuration is Lua code in `src/neovim`, and
[this list](../guides/editor/neovim-config.md#files) says what belongs in which file:

```lua
vim.opt.number = true -- set number
vim.cmd("set number") -- A line of Vimscript works too
```

## Coming from Emacs

| Emacs     | Here                                                    |
| --------- | ------------------------------------------------------- |
| MELPA     | lazy.nvim                                               |
| `init.el` | `src/neovim/init.lua`, which loads the files next to it |
| Magit     | Lazygit (`<leader>gg`) or vim-fugitive (`:Git`)         |
| which-key | which-key.nvim                                          |

There is no replacement for Org mode.

In Insert mode, `Ctrl+N`, `Ctrl+P`, `Ctrl+F`, `Ctrl+B`, `Ctrl+E` and `Ctrl+K` do not move the cursor
as in Emacs. They belong to
[the completion menu](../usage/keybindings/neovim.md#completion-insert-mode).

## Common Workflows

```bash
tmux-auto ~/Projects/name    # Go to the tmux session of a project, or start one
vi .                         # Open Neovim with the file explorer
fd name                      # Find a file by its name
```

Open files are buffers. With two or more, a line at the top shows them like tabs:

| Keys            | Action                    |
| --------------- | ------------------------- |
| `Tab` / `S-Tab` | Next and previous buffer  |
| `<leader>fb`    | Pick a buffer from a list |
| `<leader>w\|`   | Split the window          |
| `Ctrl+h/j/k/l`  | Move between the splits   |

[Debugging](../usage/workflows/debugging.md) shows how to debug in Neovim and in the shell.

## Getting Help

- `:help` or `<leader>fh` in Neovim, `man` in the shell
- [r/neovim](https://www.reddit.com/r/neovim/)
- [Neovim discussions](https://github.com/neovim/neovim/discussions)
- [Issues of this repository](https://github.com/IllyaStarikov/.dotfiles/issues)

## Rollback Plan

The setup moved every file that was in the way of a link to `~/.dotfiles.backups/<timestamp>/`. To
switch back:

```bash
# Show what would be removed and restored
~/.dotfiles/src/setup/uninstall.sh --dry-run --restore

# Remove the links and put the newest backup of each file back
~/.dotfiles/src/setup/uninstall.sh --restore
```

A file that exists by then is not overwritten, and the backups stay. To get an older version of a
file, copy it back by hand.

---

Remember: Give it 2 weeks. The productivity gains are worth the initial learning curve.
