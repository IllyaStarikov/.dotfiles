# Setup Guide

Install the dotfiles on macOS or Linux.

- [Linux](linux.md) - Supported systems, fonts, clipboard, uninstalling
- [macOS](macos.md) - Homebrew, fonts, system settings, error messages
- [Migration](migration.md) - Coming from another terminal or editor, and going back
- [Troubleshooting](troubleshooting.md) - Fixes for common problems

## Quick Install

```bash
# macOS
git clone https://github.com/IllyaStarikov/.dotfiles.git ~/.dotfiles
~/.dotfiles/src/setup/install.sh
```

```bash
# Linux: bootstrap.sh installs zsh and jq if they are missing, then runs install.sh
git clone https://github.com/IllyaStarikov/.dotfiles.git ~/.dotfiles
~/.dotfiles/src/setup/bootstrap.sh
```

`install.sh --core` installs only the essential tools, and `install.sh --symlinks` only makes the
links. See [the setup scripts](../../src/setup/README.md) for all options.

## Prerequisites

- **macOS** 15 or newer. Homebrew does not support older versions, and they lack the `jq` that
  `install.sh` needs. For Intel Macs Homebrew makes no new binary packages, so an install can take
  much longer there, and nothing tests it
- **Linux** with `apt`, `dnf` or `pacman`
- An account that may use `sudo`. On Linux it can also be root, which needs no `sudo` command

## What Gets Installed

- Command line tools: Neovim, tmux, Git, ripgrep, fd, fzf and more, from the lists in
  [`config/packages.json`](../../config/packages.json). Delete a name there to leave it out
- Zsh as the login shell, with the Starship prompt. The first shell you open installs Zinit
- Links from your home directory to the configs in this repository. A file that is in the way
  moves to `~/.dotfiles.backups/`
- On macOS: Homebrew, Nerd Fonts and the system settings in
  [`config/macos-defaults.json`](../../config/macos-defaults.json)

## Post-Installation

Open a new terminal, then:

```bash
theme auto          # Light or dark, like the system
nvim                # Language servers install in the background
```

Plain `theme` opens a picker with every theme. `:checkhealth` in Neovim shows what is missing, and
`:Mason` lists the language servers.

## Customization

Settings for one machine go in files that are not part of the repository:

- `~/.zshrc.local` - Shell settings, read after the ones in the repository
- `~/.gitconfig.local` - Git identity, signing key and other settings, which override the repository

Neovim has no such file. `~/.config/nvim` is a link to `src/neovim`, so whatever you add there, also
in `after/`, is a change in the repository.

## Updating

```bash
update                               # Pull the repository, update packages and plugins
~/.dotfiles/src/setup/symlinks.sh    # Make the links that update says are missing
```

## Troubleshooting

**Some packages failed**: The end of the output names them. The reasons are in the log in
`~/.local/state/dotfiles/`

**The shell is not Zsh**: Run `chsh -s /bin/zsh` on macOS or `chsh -s "$(command -v zsh)"` on Linux,
then log in again

**Icons are missing**: Restart the terminal. On Linux, [install a font](linux.md#fonts) first

**Permission errors**: Do not run the scripts with `sudo`. They ask for it where they need it
