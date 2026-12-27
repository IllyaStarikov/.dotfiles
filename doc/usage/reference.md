# Quick Reference Card

> **Essential commands and shortcuts for daily use**

## Most Used Commands

### Navigation

```bash
z project        # Jump to project directory
cd -            # Previous directory
..              # Up one level
l               # List with details
lt              # Tree view
fd | fzf        # Find files interactively
```

### Git Workflow

```bash
gs              # Status
gaa             # Add all
gcm "fix: bug"  # Commit
gp              # Push
gpl             # Pull
gl              # Log (graph view)
gco -           # Previous branch
lazygit         # Visual UI
```

### Search & Edit

```bash
rg "TODO"       # Search in files
fd -e py        # Find Python files
vi file.py      # Edit with Neovim
code            # Open this directory in VS Code, where it is installed
```

### System

```bash
htop            # System monitor
duf             # Disk usage
theme           # Pick a theme
theme auto      # Follow the light or dark mode of the system
update-dotfiles # Update everything
cleanup         # Delete .DS_Store and .pyc files below this directory
```

## Neovim Essentials

**Leader** = `Space`

### Files & Search

`<leader>ff` Find files
`<leader>fg` Grep text
`<leader>fb` Buffers
`<leader>fr` Recent

### Code Navigation

`gd` Definition
`gr` References
`K` Hover documentation
`<leader>ca` Actions

### AI Assistant

`<leader>ac` Chat
`<leader>ao` Optimize (visual)
`<leader>ae` Explain (visual)

### Git

`<leader>gg` LazyGit
`]c` Next hunk
`[c` Previous hunk

## tmux Commands

**Prefix** = `Ctrl-a`

### Sessions & Windows

`C-a s` List sessions
`C-a c` New window
`C-a n` Next window
`C-a ,` Rename

### Panes

`C-a |` Split vertical
`C-a -` Split horizontal
`C-a h/j/k/l` Navigate
`C-a z` Zoom toggle

### Copy Mode

`C-a [` Enter
`v` Select
`y` Copy
`C-a ]` Paste

## Shell Shortcuts

### Command Line

`C-r` History search
`C-t` File picker
`ESC` Vi mode
`TAB` Complete

### Vi Mode (after ESC)

`h/l` Move left/right
`w/b` Word forward/back
`dd` Delete line
`u` Undo

## One-Liners

### Quick Tasks

```bash
# Find and edit TODO
vi "$(rg -l TODO | fzf)"

# Git sync
gco main && gpl && gco -

# New feature branch
gcb feature/name

# Search and replace
fd -e py -x sd 'old' 'new'
```

### System Info

```bash
# What's using port 3000?
lsof -i :3000

# Disk usage by directory
dust -d 1

# Network connections
netstat -an | grep LISTEN
```

## Emergency

### Recovery

```bash
# Undo last commit
git undo

# Kill process on port
lsof -ti tcp:3000 -sTCP:LISTEN | xargs kill

# Reset shell
exec zsh

# Fix permissions
sudo chown -R $(whoami) .

# Restore Neovim: remove its plugins, tools and cache, then install the plugins again.
# Undo history, scratch notes and sessions stay.
nvim-clean
nvim
```

### Debug

```bash
# Check health
nvim +checkhealth
brew doctor
which -a command

# Logs
tail -f log.txt
journalctl -f   # Linux

# Profile performance
time command
htop
```

---

Print with: `bat doc/usage/reference.md`
