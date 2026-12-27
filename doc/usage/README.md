# Usage Reference

> **Quick reference documentation for daily development**

## Purpose

This section provides:

- **Command references** - Quick lookup for aliases and shortcuts
- **Keybinding maps** - Complete keyboard shortcuts across all tools
- **Workflow guides** - Step-by-step procedures for common tasks

For configuration details and customization, see [Guides](../guides/README.md).

## Quick Start

**[📋 Quick Reference Card](reference.md)** One-page essential commands

## Quick Command Reference

```bash
# NAVIGATION           # FILE OPERATIONS      # GIT WORKFLOW
z project             l                      gs
cd -                  lt                     gaa
..                    tree                   gcm "message"
dotfiles              fd | fzf               gp

# SEARCH               # SYSTEM               # DEVELOPMENT
rg "pattern"          htop                   vi file.py
fd name               duf                    tmux a
fzf                   theme                  lazygit
```

## Essential Keybindings

```vim
# NEOVIM               # TMUX                 # SHELL
<leader>ff Find file   C-a c  New window     C-r  History search
<leader>fg Grep text   C-a |  Split vert     C-t  File picker
gd  Go to definition   C-a n  Next window    ESC  Vi mode
K   Show hover docs    C-a [  Copy mode      TAB  Completion
```

## Reference Sections

### [Commands](commands/)

Quick lookup for all command aliases:

- **[Git Commands](commands/git.md)** - Version control aliases
- **[Shell Commands](commands/shell.md)** - Zsh aliases and functions
- **[Modern CLI](commands/modern-cli.md)** - Tool replacements
- **[Tools Comparison](commands/tools-comparison.md)** - Where the replacements behave differently

### [Keybindings](keybindings/)

Complete keyboard reference:

- **[Neovim](keybindings/neovim.md)** - Editor shortcuts
- **[tmux](keybindings/tmux.md)** - Multiplexer keys
- **[Shell](keybindings/shell.md)** - Terminal shortcuts

### [Workflows](workflows/)

Step-by-step guides:

- **[Daily Development](workflows/daily.md)** - Morning to evening workflow
- **[Feature Development](workflows/features.md)** - Branch to deployment
- **[Code Review](workflows/review.md)** - PR and review process
- **[Debugging](workflows/debugging.md)** - Troubleshooting guide

### [Tool References](tools/)

Individual tool guides:

- **[Neovim](tools/neovim.md)** - Editor reference
- **[tmux](tools/tmux.md)** - Multiplexer reference
- **[Git](tools/git.md)** - Version control reference
- **[WezTerm](tools/wezterm.md)** - Terminal reference
- **[kitty](tools/kitty.md)** - Terminal reference
- **[Alacritty](tools/alacritty.md)** - Terminal reference

## Common Tasks

### Find Files

```bash
fd | fzf              # Pick a file; C-t puts one on the command line
fd -e py | fzf        # Find Python files
<leader>ff            # Find files in Neovim
```

### Search Text

```bash
rg "TODO"             # Search for TODOs
rg -t py "class"      # Search Python files
<leader>fg            # Grep in Neovim
```

### Git Operations

```bash
gaa && gcm "fix: bug" && gp  # Quick commit
lazygit               # Visual Git UI
<leader>gg            # LazyGit in Neovim
```

### AI Assistance

```vim
<leader>ac            # Open AI chat
<leader>aa            # Show AI actions
Select text + <leader>ao  # Optimize code
Select text + <leader>ae  # Explain code
```

## Navigation Tips

1. **Need a command?** Check [Commands](commands/)
2. **Forgot a shortcut?** See [Keybindings](keybindings/)
3. **Starting a task?** Follow [Workflows](workflows/)
4. **Tool-specific?** Browse [Tool References](tools/)

## Performance Tips

### Fast Navigation

- `z` instead of `cd` - learns your habits
- `fd` for fast file finding
- `C-r` for command history search

### Efficient Editing

- `gaa && gcm "message" && gp` for quick commits
- `<leader>cf` to format the file
- `<leader>ca` for the code actions of the language server
- Snippets for boilerplate code

### Tool Selection

- `rg` over `grep` - faster, and skips what `.gitignore` lists
- `fd` over `find` - simpler patterns
- `eza` over `ls` - git status (`l`) and trees (`lt`)
- `bat` over `cat` - syntax highlighting

## Getting Help

### In-Tool Help

- **Neovim** - `:help keyword` or `K` on function
- **tmux** - `C-a ?` for keybindings
- **Shell** - `man command`
- **Git** - `git help command`

### Diagnostics

- **Neovim** - `:checkhealth`
- **Shell** - `which command`
- **System** - `brew doctor`

## Configuration Files

| Tool      | Config Location        | Edit Command                    |
| --------- | ---------------------- | ------------------------------- |
| Zsh       | `~/.zshrc`             | `zshconfig`                     |
| Neovim    | `~/.config/nvim/`      | `vimconfig`                     |
| tmux      | `~/.tmux.conf`         | `tmuxconfig`                    |
| Git       | `~/.gitconfig`         | `gitconfig`                     |
| WezTerm   | `~/.config/wezterm/`   | `weztermconfig`                 |
| kitty     | `~/.config/kitty/`     | `vi ~/.config/kitty/kitty.conf` |
| Alacritty | `~/.config/alacritty/` | `alacrittyconfig`               |

## Troubleshooting

See [Setup Troubleshooting](../setup/troubleshooting.md) for solutions to common issues.

## Learning Resources

### Recommended Path

1. Start with [Daily Workflow](workflows/daily.md)
2. Learn [Essential Keybindings](keybindings/README.md)
3. Master [Git Commands](commands/git.md)
4. Explore [Tool References](tools/)

---

<p align="center">
  <a href="../README.md">← Back to Documentation</a> •
  <a href="../setup/README.md">Setup Guide →</a>
</p>
