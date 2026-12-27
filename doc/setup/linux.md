# Linux Setup Guide

What is different on Linux. The [Setup Guide](README.md) covers the rest.

## Supported Systems

`install.sh` works with these package managers:

| Package manager | Distributions  | Tested in CI |
| --------------- | -------------- | ------------ |
| `apt`           | Debian, Ubuntu | Ubuntu       |
| `dnf`           | Fedora         | No           |
| `pacman`        | Arch Linux     | Arch Linux   |

On a system with none of them it installs nothing and stops with an error. To only make the links,
run `install.sh --symlinks`, which needs no package manager.

Some tools are downloaded as binaries for x86_64 and arm64. Other processors go without them. WSL is
not tested. `install.sh` refuses systems without glibc, such as Alpine Linux.

## Installation

```bash
sudo apt-get install git    # Fedora: sudo dnf install git. Arch: sudo pacman -Syu git
git clone https://github.com/IllyaStarikov/.dotfiles.git ~/.dotfiles
~/.dotfiles/src/setup/bootstrap.sh
```

`install.sh` is a Zsh script that reads its package lists with `jq`, and a new system has neither.
`bootstrap.sh` installs what is missing and then runs `install.sh` with the same options, for
example `bootstrap.sh --core`. To do its part by hand:

```bash
# Debian, Ubuntu
sudo apt-get install zsh git curl jq

# Fedora
sudo dnf install zsh git curl jq

# Arch Linux
sudo pacman -Syu zsh git curl jq
```

### What Else Is Different

- **Neovim**: If the packaged version is older than 0.12, `install.sh` adds the official release in
  `~/.local/opt` and links it as `~/.local/bin/nvim`
- **Terminals**: A full install adds WezTerm and Alacritty. On Debian and Ubuntu, Alacritty is
  built with `cargo`, or comes from Snap if there is no `cargo`
- **i3**: Its config is linked to `~/.config/i3/config`

## Post-Installation

### Fonts

`install.sh` installs no fonts on Linux. The terminal configs use JetBrainsMono Nerd Font:

```bash
mkdir -p ~/.local/share/fonts/JetBrainsMono
curl -fL https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.tar.xz \
  | tar -xJ -C ~/.local/share/fonts/JetBrainsMono
fc-cache -f

# Check the result
fc-list | grep "JetBrainsMono Nerd Font"
```

Then restart the terminal. If `fc-cache` is missing, install the package `fontconfig`.

### Clipboard

tmux, Neovim and the `copy` and `paste` commands need a program that reaches the clipboard:
`wl-clipboard` in a Wayland session, `xclip` or `xsel` in an X11 session.

```bash
# Debian, Ubuntu
sudo apt-get install wl-clipboard xclip

# Fedora
sudo dnf install wl-clipboard xclip

# Arch Linux
sudo pacman -S wl-clipboard xclip
```

Over SSH, tmux and Neovim copy through the terminal and need none of them.

### Theme

```bash
theme auto    # Light or dark, like GNOME
theme light
theme dark
```

`theme auto` asks `gsettings` for the color scheme of GNOME. Without `gsettings` it picks the dark
theme. It does not follow later changes: run it again when the desktop changes.

### Login Shell

`install.sh` makes Zsh the login shell. If that failed:

```bash
chsh -s "$(command -v zsh)"
```

Log out and in again for it to take effect.

## Troubleshooting

**A command is not found after the installation**: Open a new terminal, or run `exec zsh`. Some
tools are in `~/.local/bin`, which only the new shell has in its `PATH`.

**Neovim plugins are missing**: Install the versions in `lazy-lock.json`, then look for errors:

```bash
nvim --headless "+Lazy! restore" +qa
nvim +checkhealth
```

See [Troubleshooting](troubleshooting.md) for problems that are not specific to Linux.

## Uninstallation

```bash
# Show what would be removed
~/.dotfiles/src/setup/uninstall.sh --dry-run

# Remove the links
~/.dotfiles/src/setup/uninstall.sh
```

The packages, the repository and the files that the setup generated stay. More options:

- `uninstall.sh --restore` also puts the newest backup of each file back
- `uninstall.sh --purge` also deletes the generated files, which it lists
- `uninstall.sh --full` also deletes the repository, with the private clone in
  `~/.dotfiles/.dotfiles.private`. It stops if either has uncommitted, stashed or
  unpushed work

Do not delete `~/.dotfiles` by hand. That checks for no unpushed work and leaves links to files that
are gone.

If you also remove Zsh, first choose another login shell: `chsh -s /bin/bash`.
