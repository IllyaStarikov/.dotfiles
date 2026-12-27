# Daily Development Workflow

> **From startup to shutdown - optimized daily patterns**

## Morning Startup

### 1. Launch Environment

```bash
# In your terminal: follow the light or dark mode of the system
theme auto
```

### 2. Resume Work Session

```bash
# Check for existing sessions
tmux ls

# Attach to yesterday's session
tmux a

# Or start fresh with a layout: list the projects, then start one
tmuxinator list
tmuxinator start dev
```

### 3. System Updates

```bash
# Show what an update would do
update-dotfiles --dry-run

# Update all tools and packages
update-dotfiles
```

This updates, where they are installed:

- the dotfiles, the plugins of Zsh and Neovim, and Neovim's language servers
- Homebrew, App Store apps (with `mas`), and on Linux the system packages (with `sudo`)
- Node (with `fnm`: the default becomes the newest LTS), the Rust toolchain and the Go tools
- the global packages of npm, Yarn, pnpm, pipx, RubyGems and Cargo
- the models of Ollama

It leaves pip packages alone.

### 4. Project Navigation

```bash
# Jump to project
z myproject

# Check git status
gs

# Or use visual git
lazygit
```

## Development Workflow

### Starting a Feature

```bash
# 1. Ensure main is up to date
gco main && gpl

# 2. Create feature branch
gcb feature/new-widget
# or the full command
git checkout -b feature/new-widget

# 3. Open editor
vi .
```

### Coding Session

#### In Neovim

```vim
" Find code
<leader>ff      " Find files
<leader>fg      " Grep the project

" Get AI assistance
<leader>ac      " Chat with the AI
<leader>aa      " Actions of the AI

" Navigate code
gd              " Go to definition
K               " Hover documentation
<leader>ca      " Code actions of the language server
```

#### Testing Changes

```bash
# Run tests
npm test
```

### Committing Work

```bash
# Review changes
gd              # git diff

# Stage changes
gaa             # Add all
# or selective
ga file.js      # Add specific

# Commit with message
gcm "feat: add new widget"

# Or the full command
git commit -m "feat: add new widget"
```

## Collaboration

### Pull Request Workflow

```bash
# Push to remote (set upstream)
gp -u origin HEAD

# Create PR
gh pr create

# Or web interface
gh pr create --web
```

### Code Review

```bash
# List PRs
gh pr list

# Checkout PR locally
gh pr checkout 123

# Review in editor
vi .
:DiffviewOpen main...HEAD
```

## Context Switching

### Between Projects

```bash
# Stash current work
gst push -m "WIP: feature"

# Switch project
z other-project

# Later, return and restore
z myproject
gstp
```

### Between Branches

```bash
# Quick switch
gco -          # Previous branch
gco main       # Main branch

# Interactive selection
git branch --format='%(refname:short)' | fzf | xargs git checkout
```

## End of Day

### Save Work State

```bash
# In Neovim: write all buffers and exit
:wqa

# Commit WIP if needed
gaa && gcm "WIP: end of day"
# or the one-shot alias
gwip
```

Neovim saves the session of a directory when it exits. To restore it, start `vi` in that directory
without a file, and press `s`.

### Clean Up

```vim
<leader>bo      " Close the other buffers
:qa             " Exit Neovim
```

### Preserve Session

```bash
# Detach tmux (keeps running)
C-a d

# Or end the session, with all its programs
tmux kill-session
```

## Time-Saving Patterns

### Quick File Edits

```bash
# Find and edit
vi "$(fd -e py | fzf)"

# Edit all files with a pattern
vi $(rg -l "TODO")
```

### Bulk Operations

```bash
# Format all Python files
fd -e py -X fixy

# Update all TODOs, and keep each old file as .bak
rg -l0 "TODO" | xargs -0 sed -i.bak 's/TODO/FIXME/g'
```

### Quick Searches

```bash
# Find all TODOs
todos

# Find in specific type
rg -t py "class.*Widget"

# Interactive search
rg "pattern" | fzf
```

## Productivity Tips

### Morning

1. **Update first** - Keep tools current
2. **Review yesterday** - Check git log/status
3. **Plan tasks** - Use TODO comments

### During Day

1. **Commit often** - Small, focused commits
2. **Use AI assist** - Don't struggle alone
3. **Take breaks** - Use pomodoro technique

### Evening

1. **Clean commits** - Squash/rebase if needed
2. **Document** - Update comments/docs
3. **Save state** - Session management

## Emergency Commands

### Git Recovery

```bash
# Undo last commit
git undo

# Reset to remote
gf && git reset --hard @{upstream}

# Recover lost work
git reflog
```

### Process Issues

```bash
# Find a process by name, then end it by its number
psg node
kill 12345

# End what listens on port 3000
lsof -ti tcp:3000 -sTCP:LISTEN | xargs kill

# System monitor
htop
```

### Quick Fixes

```bash
# Reload shell
reload

# Fix permissions
sudo chown -R $(whoami) .

# Clear caches
rm -rf node_modules && npm i
```

---

<p align="center">
  <a href="README.md">← Back to Workflows</a>
</p>
