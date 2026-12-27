# Troubleshooting Guide

> **Solutions for common setup and configuration issues**

## Quick Diagnostics

```bash
brew doctor                     # Homebrew issues
nvim +checkhealth               # Neovim configuration
tmux info                       # tmux server status
echo $SHELL                     # Current shell
```

## Installation Issues

### Homebrew Problems

**"Cannot install under Rosetta 2 in ARM default prefix"**

The terminal runs as an Intel program. Run Homebrew as an Apple Silicon one:

```bash
arch -arm64 brew install <package>
```

**"Cannot install in Homebrew on ARM processor in Intel default prefix"**

This is an Intel Homebrew in `/usr/local`, for example from an older Mac. Install
[Homebrew](https://brew.sh) again. The new one goes to `/opt/homebrew`, and the shell looks there
first.

**Permission denied errors**

```bash
# Names the directories that you cannot write to, and the commands that repair them
brew doctor
```

**No formulae found**

```bash
# Get the current list of packages
brew update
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

# List the loaded plugins
zinit plugins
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

```vim
:checkhealth nvim-treesitter    " Whether something is missing, such as the tree-sitter command
:TSUpdate                       " Update the parsers
:TSInstall! lua                 " Build the parser of one language again
:TSLog                          " What went wrong
```

Neovim installs the parsers for the most common languages by itself.

### tmux Problems

#### Issue: "no server running" or "error connecting"

There is no session yet, or the last one has ended. Start one:

```bash
tmux new -s main
```

### Terminal Display Issues

#### Issue: Broken characters/icons

```bash
# Whether macOS knows the font
atsutil fonts -list | grep "JetBrainsMono Nerd Font"

# Install it again
brew reinstall --cask font-jetbrains-mono-nerd-font
```

Then restart the terminal. On Linux, [install the font by hand](linux.md#fonts).

#### Issue: Colors not displaying correctly

```bash
# In tmux, this prints tmux-256color and truecolor
echo $TERM $COLORTERM

# Whether the system knows the terminal, and its number of colors
infocmp $TERM | grep colors
```

The terminal and tmux set `TERM`, so do not set it in a shell file. If a server does not know your
terminal, give it the name of one that it knows: `TERM=xterm-256color ssh <host>`.

## Performance Issues

### Slow Shell Startup

```bash
# How long the start takes. The plugins load after it
time zsh -ic exit

# Which functions take the time
zsh -fic 'zmodload zsh/zprof; source ~/.zshenv; source ~/.zshrc; zprof' | head -20

# How long each plugin took to load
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

`~/.dotfiles` is not a clone, for example because it comes from a ZIP file. `git init` does not make
it one: the commits would be missing, and `update` could not pull. Replace it with a new clone, see
[Complete Reset](#complete-reset).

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

On a Mac:

```bash
# Test the Wi-Fi, the router, DNS and the internet, and say what is wrong
wifi-debug

# Try other DNS servers, then go back to those of the network
sudo networksetup -setdnsservers Wi-Fi 8.8.8.8 8.8.4.4
sudo networksetup -setdnsservers Wi-Fi empty

# Forget the names that were looked up
sudo dscacheutil -flushcache
```

### Issue: SSL certificate errors

```bash
# Install the certificates of Homebrew again
brew reinstall ca-certificates

# For Python
pip install --upgrade certifi
```

## Recovery Procedures

### Complete Reset

```bash
mv ~/.dotfiles ~/.dotfiles.old
git clone https://github.com/IllyaStarikov/.dotfiles.git ~/.dotfiles

# The clone does not include the private configs
[[ -d ~/.dotfiles.old/.dotfiles.private ]] && mv ~/.dotfiles.old/.dotfiles.private ~/.dotfiles/

~/.dotfiles/src/setup/install.sh
```

`~/.dotfiles.old` still has your changes. Delete it when you have taken over what you need.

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
