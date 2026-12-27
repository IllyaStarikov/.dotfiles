# Setup & Installation

Automated installation system for dotfiles across macOS and Linux.

## Quick Start

```bash
# Full installation (15-30 min)
./src/setup/install.sh

# Core tools only (5-10 min)
./src/setup/install.sh --core

# Symlinks only (a few seconds)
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

Main installation script with platform detection. It writes a log to `~/.local/state/dotfiles/`
(below `$XDG_STATE_HOME` if that is set) and keeps the last 10. A package that fails to install does
not stop it: the end of the output names everything that failed, and the log has the reasons.

**Options:**

- `--full` - Install everything (the default)
- `--core` - Essential packages only
- `--symlinks` - Create symlinks only
- `--dry-run` - With `--symlinks`: show the links without creating them. The other modes have no
  dry run
- `--skip-brew` - Skip Homebrew (work machines)
- `--force-brew` - Cancel an earlier `--skip-brew`
- `--verbose` - Trace every command

**Platforms:**

- macOS (Apple Silicon; Intel is not tested, and Homebrew makes no new binary packages for it)
- Linux with apt (Debian, Ubuntu), dnf (Fedora) or pacman (Arch). On other Linux systems only
  `--symlinks` works. As root it needs no `sudo`

### bootstrap.sh

Installs zsh, git, curl and jq if a fresh Linux system lacks them, then runs `install.sh` with the
same arguments. It needs only a POSIX shell: `sh src/setup/bootstrap.sh --core`.

### update.sh

Updates everything in place (`update` alias): Homebrew formulae and casks, pipx, npm,
gems, Rust/cargo, Go tools, Node LTS via fnm, Neovim plugins (`Lazy! sync`, which also
rebuilds Tree-sitter parsers), Mason packages (`:MasonUpdate` then `:MasonUpgradeAll`),
Zinit and its plugins, and the dotfiles repo itself.

The repo is pulled before the Neovim plugins are synced. With local edits in it, only a fast-forward
is tried. Local commits that cannot be rebased stay as they were, and an unfinished rebase is left
alone. New files that need a link are listed, not linked. A step that fails does not stop the later
ones, but the exit status is then 1. On Linux it needs no `sudo` as root.

**Options:**

- `--dry-run` - Show what would change, change nothing
- `--skip-system`, `--skip-packages`, `--skip-languages`, `--skip-tools` - Leave out a part
- `--docker-prune` - Also delete stopped Docker containers, unused images built over 7 days ago,
  unused networks and anonymous volumes
- `--verbose` - Trace every command

### symlinks.sh

Creates dotfile symlinks. A file or link that is in the way is moved to
`~/.dotfiles.backups/<timestamp>/`, at the path it had below the home directory, and listed in
that directory's `.manifest`. A link that is already correct is left alone. The summary counts
failures, and the script exits 1 if any link could not be made.

It then removes links into this repository that lead nowhere or that only an older version made. It
looks in the directories that hold its own links, and leaves links into `.dotfiles.private` alone.
Last, it generates the Neovim colorschemes that are missing from `~/.cache/nvim/colors` or older
than their sources. If that fails for one, Neovim tries again when it needs it.

The linked git config signs commits with `~/.ssh/id_rsa.pub`. If this machine does not have the key,
git refuses every commit, so the summary ends with a warning and the two ways out: choose another
key with [`setup-git-signing`](../git/README.md), or turn signing off in `~/.gitconfig.local`.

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
src/language/markdownlint.json → ~/.markdownlintrc
src/language/pyproject.toml → ~/.config/black
```

`pyproject.toml` is linked as black's user-level config and not as `~/pyproject.toml`: uv would
treat the whole home directory as one project. `~/.markdownlintrc` is the one name that markdownlint
looks for above the current directory. `clangd_config.yaml` is linked where clangd looks for it: as
`~/Library/Preferences/clangd/config.yaml` on macOS and `~/.config/clangd/config.yaml` on Linux.

### uninstall.sh

Removes the links that point into this repository, also those that only an older version made. It
looks in `~`, `~/.local/bin`, `~/.config`, the directories directly below that, and clangd's
directory in `~/Library/Preferences`. Everything else stays. At the end it lists the files that the
theme switcher, the shell and the setup scripts generated: theme settings, caches, logs and old
theme backups.

**Options:**

- `--dry-run` - Show what would happen, change nothing
- `--restore` - Afterwards put the newest backup of each file back. Looks through every
  directory in `~/.dotfiles.backups/`, never overwrites an existing file and keeps the backups
- `--purge` - Also delete the listed generated files. Never touches `~/.dotfiles.backups/`
- `--full` - Also delete the repository, including the nested `.dotfiles.private`. Stops before
  removing anything if either has uncommitted, stashed or unpushed work, or if git cannot tell.
  Otherwise asks you to type the directory name. Generated files stay unless you add `--purge`
- `--yes` - Skip that question; required when there is no terminal
- `--force` - Let `--full` delete work that exists nowhere else

## Packages Installed

A full install takes its package lists from [`config/packages.json`](../../config/packages.json),
with one list for each group of Homebrew packages and one for each Linux package manager. To leave a
package out, delete it there. `jq` reads the file, so the installer gets it first where it is
missing, and stops if the lists cannot be read. On a Mac with neither Homebrew nor `jq` it asks you
to install [Homebrew](https://brew.sh) yourself.

On Linux it also installs Starship, lazygit, Alacritty, WezTerm, Rust, the tree-sitter CLI and fnm.
If the packaged Neovim is older than 0.12, it adds the official release in `~/.local/opt` and links
it as `~/.local/bin/nvim`. If the distribution has no gitleaks that is new enough for the pre-commit
hook, it adds one in `~/.local/bin`. Fonts are installed on macOS only.

`--core` skips the language tools, Neovim plugins, macOS settings and git hooks, and installs fewer
packages:

- macOS: `git`, `git-delta`, `neovim`, `tmux`, `starship`, `ripgrep` and `fd`
- Linux: the same as a full install, without Alacritty, WezTerm, Rust and fnm. On Fedora and Arch
  it also leaves out the tree-sitter CLI, which is built with Rust

## Work Machine Detection

`install.sh` asks `.dotfiles.private/bin/check-machine` which kind of machine this is. On a work
machine Homebrew may take 30 seconds to update itself and 10 minutes for each core package with its
dependencies ([`config/timeouts.json`](../../config/timeouts.json)). On a work Mac it does not
compile Python: it installs PyPy as `pypy3` and leaves `python3` alone. Homebrew is still used there
unless you add `--skip-brew`. Work configs come from `.dotfiles.private/bin/setup`, which you run
yourself afterwards.

## Safety Features

- `symlinks.sh` moves a file that is in the way to `~/.dotfiles.backups/`
- `symlinks.sh`, `uninstall.sh`, `update.sh` and `install.sh --symlinks` have a `--dry-run`
- There is no automatic rollback: to go back, run `uninstall.sh --restore`

## Troubleshooting

**Homebrew fails on macOS**: Ensure Xcode Command Line Tools installed:

```bash
xcode-select --install
```

**macOS asks for permission when Neovim debugs C, C++, Rust or Swift**: This stops it for
administrators and the `_developer` group. The installer leaves it to you, because it loosens a
security setting:

```bash
sudo DevToolsSecurity -enable
```

**Permission errors**: Don't use sudo, script handles permissions

**Work machine issues**: Use `--skip-brew` flag

**Symlink conflicts**: Run `uninstall.sh --restore`, or look in
`~/.dotfiles.backups/` for the originals

## Lessons Learned

- Never use `sudo` for dotfiles installation
- Always backup before symlinking
- Platform-specific package lists prevent errors
