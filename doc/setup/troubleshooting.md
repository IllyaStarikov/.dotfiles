# Troubleshooting Guide

> **Solutions for common setup and configuration issues**

## Quick Diagnostics

```bash
# Run comprehensive health check
nvim +checkhealth
brew doctor

# Individual component checks
brew doctor                      # Homebrew issues
nvim +checkhealth               # Neovim configuration
tmux info                       # tmux server status
echo $SHELL                     # Current shell
```

## Installation Issues

### Homebrew Problems

**Cannot install in Homebrew on ARM processor**

```bash
# Solution: Ensure correct architecture
arch -arm64 brew install <package>  # Apple Silicon
arch -x86_64 brew install <package> # Intel/Rosetta
```

**Permission denied errors**

```bash
# Fix Homebrew permissions
sudo chown -R $(whoami) $(brew --prefix)/*
brew doctor
```

**No formulae found**

```bash
# Update Homebrew
brew update
brew tap homebrew/core
```

### Shell Configuration

**Command not found after installation**

```bash
# Reload shell configuration
exec zsh -l

# Verify PATH
echo $PATH | tr ':' '\n'

# Check shell
echo $SHELL
which zsh
```

**Zinit not loading**

```bash
# Verify installation
ls -la ~/.local/share/zinit

# Reinstall if needed
rm -rf ~/.local/share/zinit
exec zsh  # Will auto-reinstall

# Check plugin loading
zinit status
```

### Neovim Issues

**Plugins not installing**

Start Neovim: it installs what is missing. In `:Lazy`, plugins that failed show their error, and
`:Lazy restore` moves every plugin to its version in `lazy-lock.json`. If that does not help, start
over:

```bash
# Delete the plugins, the Mason tools and the cache, then install them again
nvim-clean
nvim
```

`nvim-clean` keeps your undo history, scratch notes and sessions. They are in `~/.local/share/nvim`
too, so do not delete that whole directory.

#### Issue: LSP servers not working

```vim
:checkhealth vim.lsp    " Which servers run, and which are not installed
:Mason                  " What Mason has installed: i installs a server, g? lists the keys
:lsp restart            " Restart the servers of this buffer
```

Mason installs most servers by itself after Neovim has started.

#### Issue: Treesitter errors

```bash
# In Neovim
:TSUpdate
:TSInstall! all
```

### tmux Problems

#### Issue: "no server running" or "error connecting"

There is no session yet, or the last one has ended. Start one:

```bash
tmux new -s main
```

### Terminal Display Issues

#### Issue: Broken characters/icons

```bash
# Verify font installation
fc-list | grep -i "nerd"

# Reinstall fonts
brew reinstall --cask font-fira-code-nerd-font
brew reinstall --cask font-jetbrains-mono-nerd-font

# Clear font cache
sudo atsutil databases -remove
```

#### Issue: Colors not displaying correctly

```bash
# Check terminal capabilities
echo $TERM
infocmp $TERM | grep -E "colors|RGB"

# Set correct TERM
export TERM=xterm-256color  # or alacritty
```

## Performance Issues

### Slow Shell Startup

```bash
# Profile zsh startup
time zsh -i -c exit

# Detailed profiling
zsh -xvf 2>&1 | ts -i "%.s" > /tmp/zsh-startup.log

# Check for slow plugins
zinit times
```

### Neovim Startup Time

```bash
# The time of each step
nvim --startuptime startup.log +qa
```

`:Lazy profile` shows how long each plugin took to load.

### High CPU Usage

```bash
# Identify culprit
htop

# Common causes:
# - Language servers
# - File watchers
# - Background indexing
```

## Git Configuration Issues

### Issue: "fatal: not a git repository"

```bash
# Initialize git in dotfiles
cd ~/.dotfiles
git init
git remote add origin https://github.com/IllyaStarikov/.dotfiles.git
```

### Issue: Delta not working

```bash
# Verify installation
which delta

# Check git config
git config --get core.pager

# Reinstall
brew reinstall git-delta
```

## Theme Switching Problems

### Issue: Theme does not follow the system

Nothing runs in the background. Run `theme auto` after each change between light and dark.

### Issue: Some applications have the old colors

Switch to the same theme again. That replaces the files of all applications and reloads them. tmux
keeps its sessions:

```bash
theme storm                                   # The name of your theme
tmux source-file ~/.config/tmux/theme.conf    # Only tmux
tail ~/.cache/theme/theme-switch.log          # What the last switches did
```

If only Neovim has the wrong colors, `:ReloadTheme` applies the theme there again. The
[theme guide](../guides/terminal/theme-system.md#troubleshooting) has more.

## Network-Related Issues

### Issue: Package downloads failing

```bash
# Check DNS
scutil --dns

# Use alternative DNS
sudo networksetup -setdnsservers Wi-Fi 8.8.8.8 8.8.4.4

# Reset DNS cache
sudo dscacheutil -flushcache
```

### Issue: SSL certificate errors

```bash
# Update certificates
brew install ca-certificates
brew link --force ca-certificates

# For Python
pip install --upgrade certifi
```

## Recovery Procedures

### Complete Reset

```bash
# Backup current config
mv ~/.dotfiles ~/.dotfiles.backup

# Fresh installation
git clone https://github.com/IllyaStarikov/.dotfiles.git ~/.dotfiles
cd ~/.dotfiles
./src/setup/install.sh
```

### Partial Reset

```bash
# Neovim: undo history, scratch notes and sessions stay
nvim-clean

# Zsh: a new shell installs Zinit and its plugins again
rm -rf ~/.local/share/zinit ~/.cache/zsh

# Links: a file that is in the place of one moves to ~/.dotfiles.backups/
~/.dotfiles/src/setup/symlinks.sh
exec zsh
```

A running tmux takes over a changed configuration with `C-a r`. To start it anew, end all programs
in it and run `tmux kill-server`, which closes every session.

## Debug Mode

### Enable Verbose Logging

```bash
# Shell debugging
set -x  # Enable
set +x  # Disable

# Neovim debugging
nvim -V9nvim.log

# Git debugging
GIT_TRACE=1 git <command>
```

## Getting Help

### Diagnostic Information

When reporting issues, include:

```bash
# System info
sw_vers
uname -a
arch

# Tool versions
brew --version
nvim --version
tmux -V
zsh --version

# Configuration
echo $SHELL
echo $PATH
```

### Resources

- [Homebrew Troubleshooting](https://docs.brew.sh/Troubleshooting)
- [Neovim FAQ](https://neovim.io/doc/user/faq.html)
- [tmux FAQ](https://github.com/tmux/tmux/wiki/FAQ)
- [Zinit Documentation](https://github.com/zdharma-continuum/zinit)

---

<p align="center">
  <a href="README.md">← Back to Setup</a>
</p>
