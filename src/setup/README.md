# Setup & Installation

Automated installation system for dotfiles across macOS and Linux.

## Quick Start

```bash
# Full installation (15-30 min)
./src/setup/install.sh

# Core tools only (5-10 min)
./src/setup/install.sh --core

# Symlinks only (30 sec)
./src/setup/symlinks.sh
```

## Installation Modes

| Mode     | Command                   | Description          | Use Case       |
| -------- | ------------------------- | -------------------- | -------------- |
| Full     | `./install.sh`            | Complete environment | New machines   |
| Core     | `./install.sh --core`     | Essential tools      | Minimal setups |
| Symlinks | `./install.sh --symlinks` | Links only           | Config updates |

## Scripts

### install.sh

Main installation script with platform detection. It writes a log to
`~/.dotfiles-setup-<timestamp>.log`.

**Options:**

- `--full` - Install everything (the default)
- `--core` - Essential packages only
- `--symlinks` - Create symlinks only
- `--dry-run` - With `--symlinks`: show the links without creating them. The other modes have no
  dry run
- `--skip-brew` - Skip Homebrew (work machines)
- `--force-brew` - Cancel an earlier `--skip-brew`
- `--verbose` - Detailed output

**Platforms:**

- macOS (Intel & Apple Silicon)
- Linux with apt (Debian, Ubuntu), dnf (Fedora) or pacman (Arch). It stops on other systems

### bootstrap.sh

Installs zsh, git, curl and jq if a fresh Linux system lacks them, then runs `install.sh` with the
same arguments. It needs only a POSIX shell: `sh src/setup/bootstrap.sh --core`.

### update.sh

Updates everything in place (`update` alias): Homebrew formulae and casks, pipx, npm,
gems, Rust/cargo, Go tools, Node LTS via fnm, Neovim plugins (`Lazy! sync`, which also
rebuilds Tree-sitter parsers), Mason packages (`:MasonUpdate` then `:MasonUpgradeAll`),
Zinit and its plugins, and the dotfiles repo itself. `--dry-run` shows what would change;
`--skip-system`, `--skip-packages`, `--skip-languages` and `--skip-tools` narrow it.
`--docker-prune` also deletes unused Docker data, and `--verbose` shows more output.

### symlinks.sh

Creates dotfile symlinks. A file or link that is in the way is moved to
`~/.dotfiles.backups/<timestamp>/`, at the path it had below the home directory, and listed in
that directory's `.manifest`. A link that is already correct is left alone. The summary counts
failures, and the script exits 1 if any link could not be made. Links in `~/.local/bin` to files in
`src/scripts` that are gone or are not commands are removed.

**Options:**

- `--dry-run` - Show what would happen, change nothing
- `--verbose` - Trace every command
- `--force` - Accepted for compatibility, changes nothing: the script never asks and always backs up

**Key Mappings:**

```bash
src/zsh/zshrc → ~/.zshrc
src/git/gitconfig → ~/.gitconfig
src/neovim → ~/.config/nvim
src/kitty → ~/.config/kitty
src/language/ruff.toml → ~/.ruff.toml
src/language/isort.cfg → ~/.isort.cfg
src/language/pyproject.toml → ~/.config/black
```

`pyproject.toml` is linked as black's user-level config and not as `~/pyproject.toml`: uv would
treat the whole home directory as one project. A link left there by an older version is removed.

### uninstall.sh

Removes the links that point into this repository, and nothing else.

**Options:**

- `--dry-run` - Show what would happen, change nothing
- `--restore` - Afterwards put the newest backup of each file back. Looks through every
  directory in `~/.dotfiles.backups/`, never overwrites an existing file and keeps the backups
- `--full` - Also delete the repository, including the nested `.dotfiles.private`. Stops before
  removing anything if either has uncommitted, stashed or unpushed work, or if git cannot tell.
  Otherwise asks you to type the directory name
- `--yes` - Skip that question; required when there is no terminal
- `--force` - Let `--full` delete work that exists nowhere else

## Packages Installed

A full install takes its package lists from [`config/packages.json`](../../config/packages.json),
with one list for each group of Homebrew packages and one for each Linux package manager. On Linux
it also installs Starship, lazygit, Alacritty, WezTerm, Rust and the tree-sitter CLI, and a current
Neovim if the packaged one is too old. Fonts are installed on macOS only.

`--core` skips the language tools, Neovim plugins, macOS settings and git hooks, and installs fewer
packages:

- macOS: `git`, `git-delta`, `neovim`, `tmux`, `starship`, `ripgrep` and `fd`
- Linux: the same as a full install, without Alacritty, WezTerm and Rust

## Work Machine Detection

`install.sh` asks `.dotfiles.private/bin/check-machine` which kind of machine this is. On a work
machine it limits how long Homebrew may take to update and to install each package, and uses PyPy
instead of compiling Python. Homebrew is still used there unless you add `--skip-brew`. Work configs
come from `.dotfiles.private/bin/setup`, which you run yourself afterwards.

## Safety Features

- `symlinks.sh` moves a file that is in the way to `~/.dotfiles.backups/`
- `symlinks.sh`, `uninstall.sh`, `update.sh` and `install.sh --symlinks` have a `--dry-run`
- There is no automatic rollback: to go back, run `uninstall.sh --restore`

## Troubleshooting

**Homebrew fails on macOS**: Ensure Xcode Command Line Tools installed:

```bash
xcode-select --install
```

**Permission errors**: Don't use sudo, script handles permissions

**Work machine issues**: Use `--skip-brew` flag

**Symlink conflicts**: Run `uninstall.sh --restore`, or look in
`~/.dotfiles.backups/` for the originals

## Lessons Learned

- Never use `sudo` for dotfiles installation
- Always backup before symlinking
- Platform-specific package lists prevent errors
