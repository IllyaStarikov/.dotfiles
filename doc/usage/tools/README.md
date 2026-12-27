# Tool References

> **Detailed documentation for individual development tools**

## Overview

This section provides comprehensive reference documentation for each major tool in our development environment. Each guide includes configuration, commands, shortcuts, and integration details.

## Available Tools

### [Neovim](neovim.md)

Modern text editor:

- Modal editing system
- Plugin ecosystem
- LSP integration
- AI assistance

### [tmux](tmux.md)

Terminal multiplexer:

- Session management
- Window and pane control
- Copy mode
- Status line

### [Git](git.md)

Version control:

- Extensive aliases
- Workflow commands
- GitHub integration
- Advanced features

### [WezTerm](wezterm.md)

GPU-accelerated terminal, configured in Lua:

- Tabs, panes and shortcuts
- Theme integration
- SSH domains

### [kitty](kitty.md)

GPU-accelerated terminal:

- Tabs, layouts and shortcuts
- Images
- Remote control

### [Alacritty](alacritty.md)

Small GPU-accelerated terminal, for use with tmux:

- Shortcuts and vi mode
- Theme integration
- What to use instead on a Mac

## Quick Tool Comparison

### Text Editing

| Feature        | Neovim        | VS Code     | Vim       |
| -------------- | ------------- | ----------- | --------- |
| Startup speed  | ⚡ Fast       | 🐌 Slow     | ⚡ Fast   |
| Plugin system  | lazy.nvim     | Marketplace | Vimscript |
| LSP support    | Native        | Native      | Plugin    |
| AI integration | CodeCompanion | Copilot     | Limited   |

### Terminal Tools

| Feature                   | WezTerm      | kitty       | Alacritty  |
| ------------------------- | ------------ | ----------- | ---------- |
| Config format             | Lua          | `key value` | TOML       |
| Tabs and splits           | ✓            | ✓           | With tmux  |
| Images                    | ✓            | ✓           | ✗          |
| Installed by `install.sh` | macOS, Linux | ✗           | Linux only |

### Multiplexing

| Feature             | tmux | Screen  | Native tabs |
| ------------------- | ---- | ------- | ----------- |
| Persistent sessions | ✓    | ✓       | ✗           |
| Split panes         | ✓    | Limited | ✗           |
| Scriptable          | ✓    | ✓       | ✗           |
| Remote work         | ✓    | ✓       | ✗           |

## Tool Integration

### Editor + Terminal

```bash
# Move between splits
C-h/j/k/l      # In Neovim
C-a h/j/k/l    # In tmux

# Quick edit
vi file.txt    # Opens in Neovim
```

### Git + Editor

```vim
:Git         # Fugitive in Neovim
<leader>gg   # LazyGit integration
gs           # Git status in shell
```

### Theme Synchronization

`theme` changes the terminals, tmux and Neovim together, also the ones that are open. `theme auto`
follows the light or dark mode of the system.

## Learning Resources

### Getting Started

1. **Neovim**: Start with `nvim --clean +Tutor`
2. **tmux**: Try `man tmux`
3. **Git**: Use `git help tutorial`
4. **Terminals**: The shortcuts of [WezTerm](wezterm.md#keyboard-shortcuts),
   [kitty](kitty.md#keyboard-shortcuts) and [Alacritty](alacritty.md#keyboard-shortcuts)

### Advanced Usage

- **Neovim**: `:help usr_toc`
- **tmux**: Prefix + `?` for keybindings
- **Git**: `git help workflows`

## Tool Selection Philosophy

Our tool choices prioritize:

1. **Performance** - Fast startup and operation
2. **Extensibility** - Rich plugin ecosystems
3. **Integration** - Tools work together
4. **Efficiency** - Keyboard-driven workflows

## Customization

Each tool can be customized:

| Tool      | Config Location        | Format      |
| --------- | ---------------------- | ----------- |
| Neovim    | `~/.config/nvim/`      | Lua         |
| tmux      | `~/.tmux.conf`         | Shell       |
| Git       | `~/.gitconfig`         | INI         |
| WezTerm   | `~/.config/wezterm/`   | Lua         |
| kitty     | `~/.config/kitty/`     | kitty's own |
| Alacritty | `~/.config/alacritty/` | TOML        |

## Quick Commands

```bash
# Edit configurations
vimconfig     # Neovim config
tmuxconfig    # tmux config
gitconfig     # Git config

# Reload configurations
:ReloadConfig    # In Neovim: restarts it
C-a r            # In tmux
source ~/.zshrc  # Shell
```

---

<p align="center">
  <a href="../README.md">← Back to Usage</a>
</p>
