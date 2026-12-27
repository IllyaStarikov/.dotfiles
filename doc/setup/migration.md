# Migration Guide

> **Transitioning from other development environments**

## Coming from Default macOS Terminal

### What's Different

**Terminal** `Terminal.app` → [Alacritty](https://alacritty.org/)
GPU-accelerated, TOML configuration, better performance

**Shell** `bash` → [Zsh](https://www.zsh.org/) with [Zinit](https://github.com/zdharma-continuum/zinit)
Better completion, fast plugin loading, turbo mode

**Editor** `nano/vi` → [Neovim](https://neovim.io/)
Modern Lua config, LSP support, plugins

### Key Adjustments

1. **Copy/Paste** Still `Cmd+C/V` in Alacritty
2. **New tabs** `Cmd+N` for new window (not tabs)
3. **Settings** Edit config files, not preferences GUI

## Coming from iTerm2

### Feature Mapping

| iTerm2 Feature    | Our Equivalent              |
| ----------------- | --------------------------- |
| Profiles          | Alacritty + theme switcher  |
| Split panes       | tmux (`C-a \|` and `C-a -`) |
| Hotkey window     | tmux sessions               |
| Shell integration | Starship prompt             |
| Triggers          | Shell functions/aliases     |

### Migration Steps

```bash
# Export iTerm2 colors (if custom)
# Then adapt to Alacritty TOML format

# Move shell configs
cat ~/.bash_profile >> ~/.zshrc.local
```

## Coming from VS Code

### Equivalent Features

**File explorer** `<leader>oe`, or `<leader>ff` to find a file
**Command palette** `<leader>fc` or `:`
**Terminal** `<leader>tt` (floating)
**Git integration** `<leader>gg` (LazyGit)
**Extensions** Lazy.nvim plugins

### Muscle Memory Transitions

| VS Code       | Neovim       |
| ------------- | ------------ |
| `Cmd+P`       | `<leader>ff` |
| `Cmd+Shift+P` | `<leader>fc` |
| `F12`         | `gd`         |
| `Shift+F12`   | `gr`         |
| `Cmd+/`       | `<leader>/`  |
| `Ctrl+\``     | `<leader>tt` |

### Installing VS Code Features

```lua
-- Add to lua/config/plugins.lua for VS Code-like features:
-- File tree: neo-tree.nvim (already included)
-- Minimap: minimap.vim
-- Breadcrumbs: barbecue.nvim
-- Inline hints: lsp-inlayhints.nvim
```

## Coming from Vim/MacVim

### What's Upgraded

**Config** `.vimrc` → `~/.config/nvim/init.lua`
**Plugins** Vundle/Pathogen → Lazy.nvim
**Completion** YouCompleteMe → Built-in LSP + Blink.cmp
**Fuzzy find** CtrlP → Telescope

### Config Migration

```bash
# Your .vimrc settings mostly work
# But consider converting to Lua:

# Vimscript
set number
set relativenumber

# Lua equivalent
vim.opt.number = true
vim.opt.relativenumber = true
```

### Plugin Equivalents

| Vim Plugin | Neovim Equivalent   |
| ---------- | ------------------- |
| NERDTree   | neo-tree.nvim       |
| CtrlP      | telescope.nvim      |
| Airline    | lualine.nvim        |
| Fugitive   | fugitive + gitsigns |
| CoC.nvim   | Native LSP + Blink  |

## Coming from Emacs

### Conceptual Mapping

**Packages** MELPA → Lazy.nvim
**Config** `.emacs.d/init.el` → `.config/nvim/init.lua`
**Org mode** → VimWiki or Neorg
**Magit** → LazyGit or Fugitive
**Which-key** → which-key.nvim

### Evil Mode Users

Most keybindings will feel familiar. Additional options:

```lua
-- Add Emacs-style keybindings where needed
vim.keymap.set('i', '<C-a>', '<Home>')
vim.keymap.set('i', '<C-e>', '<End>')
vim.keymap.set('i', '<C-k>', '<C-o>D')
```

## Common Workflows

### Project Management

**Old way** Open folder in IDE
**New way**

```bash
z project       # Jump to project
tmux new -s project  # Named session
v .             # Open Neovim
```

### File Search

**Old way** Cmd+P or Ctrl+P
**New way** `<leader>ff` in Neovim or `fd` in shell

### Multi-file Editing

**Old way** Tabs
**New way** Buffers + splits

```vim
<leader>fb      # Buffer list
:vsp file       # Vertical split
<C-w>w          # Switch splits
```

### Debugging

**Old way** IDE debugger
**New way**
DAP (Debug Adapter Protocol) in Neovim
Or terminal debugging:

```bash
# Python
python -m pdb script.py

# Node.js
node --inspect-brk app.js

# In Neovim
<leader>db      # Toggle breakpoint
<leader>dc      # Continue
```

## Performance Tips

### Startup Speed

Our setup prioritizes fast startup:
Neovim: ~150ms
Shell: <200ms
tmux: instant

Compare with:
VS Code: 2-5 seconds
IntelliJ: 10-30 seconds

### Resource Usage

Typical usage:
RAM: ~200MB total
CPU: <5% idle
GPU: Accelerated rendering

## Getting Help

### Built-in Documentation

`:help` in Neovim
`man command` in shell
`<leader>fh` search help

### Community Resources

[r/neovim](https://reddit.com/r/neovim)
[Neovim Discourse](https://neovim.discourse.group/)
[Our GitHub Issues](https://github.com/IllyaStarikov/.dotfiles/issues)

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
