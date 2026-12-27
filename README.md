# dotfiles

> 🐚 Code at the speed of thought.

![macOS](https://img.shields.io/badge/macOS-black?logo=apple)
![Linux](https://img.shields.io/badge/Linux-black?logo=linux&logoColor=white)
![Neovim](https://img.shields.io/badge/Neovim-black?logo=neovim)
![License](https://img.shields.io/github/license/IllyaStarikov/.dotfiles)

![dotfiles](template/dotfiles.png)

- **Battle-tested, production-ready dotfiles** refined over 10 years of daily use.
- **One command, everything syncs** terminal, editor, tmux, prompt all switch themes together
- **Automated tests** from single functions up to a fresh install in a container
- **20 languages, zero config** LSP, linting, formatting just work
- **One script to install, one to uninstall** links removed, your old files back if you want

|                                                  |                                                   |
| :----------------------------------------------: | :-----------------------------------------------: |
|          ![Editor](template/editor.png)          |           ![Tools](template/tools.png)            |
| **Editor** as capable as an IDE, as fast as vim  |   **Tools** that make the daily grind disappear   |
|           ![Theme](template/theme.png)           |           ![Write](template/write.png)            |
| **Theme** switching that keeps every app in sync | **Write** Markdown and LaTeX without the friction |

## Requirements

| Platform | Version                                   |
| -------- | ----------------------------------------- |
| macOS    | 15+ (Apple Silicon, or Intel with limits) |
| Ubuntu   | 26.04                                     |
| Arch     | Rolling                                   |

CI runs the core install on these two Linux systems, and on the current macOS (Apple Silicon)
without the Homebrew packages. macOS 15 is the oldest that Homebrew supports. For Intel Macs
Homebrew makes no new binary packages, so an install can take much longer there, and nothing tests
it. The installer also accepts other systems with `apt` or `dnf`, such as Debian and Fedora, but
nothing tests them.

**Prerequisites:**

- `git` 2.35+, the first with the `zdiff3` conflict style that the git config uses
- Neovim 0.12+, which the installer gets for you, also where the Linux package is older
- `zsh`, `curl` and `jq`, which `bootstrap.sh` installs on Linux
- ~5GB disk space (full install)
- Internet connection

## Install

### Quick Start

macOS:

```bash
git clone https://github.com/IllyaStarikov/.dotfiles.git ~/.dotfiles && ~/.dotfiles/src/setup/install.sh
```

Linux, where `zsh` and `jq` may be missing:

```bash
git clone https://github.com/IllyaStarikov/.dotfiles.git ~/.dotfiles && ~/.dotfiles/src/setup/bootstrap.sh
```

`bootstrap.sh` takes the same options as `install.sh`.

| Mode     | Command                           | Time      | Description          |
| -------- | --------------------------------- | --------- | -------------------- |
| Full     | `./src/setup/install.sh`            | 15-30 min | Complete environment |
| Core     | `./src/setup/install.sh --core`     | 5-10 min  | Essential tools only |
| Symlinks | `./src/setup/install.sh --symlinks` | 30 sec    | Link configs only    |

**Options:** `--skip-brew` (corporate machines) · `--verbose` · `--help`

## Try This First

```bash
theme moon              # Dark mode, everywhere, instantly
fixy messy_code.py      # Auto-format any file
nvim "+Telescope find_files"  # Fuzzy find everything
```

## Features

| Tool       | What You Get                                                         |
| ---------- | -------------------------------------------------------------------- |
| **Neovim** | 50+ plugins, ~70ms startup, LSP for 20+ languages, AI built-in       |
| **Zsh**    | Starship prompt, syntax highlighting, completions that actually work |
| **tmux**   | Vim-style keys, live CPU, memory and battery, theme-aware            |
| **Theme**  | 57 themes in 17 families, one command syncs everything                |
| **Search** | fzf + ripgrep = find anything, fast                                  |

**Languages:** Python · JavaScript · TypeScript · Go · Rust · C/C++ · Lua · Swift · LaTeX

## Keybindings

| Key           | Action          |
| ------------- | --------------- |
| `<Space>ff`   | Find files      |
| `<Space>fg`   | Live grep       |
| `<Space>oe`   | File explorer   |
| `<Space>ac`   | AI chat         |
| `<C-h/j/k/l>` | Navigate splits |
| `gcc`         | Toggle comment  |

Full reference: [Neovim keybindings](doc/usage/keybindings/neovim.md)

## Performance

| What           | Time      | Notes                                      |
| -------------- | --------- | ------------------------------------------ |
| Neovim startup | ~70ms     | ~115ms with a Lua file                     |
| Zsh startup    | ~95ms     | Warm caches                                |
| Theme switch   | ~140ms    | Without the reload of running applications |

Measured on an M1 Max that was busy with other work. To measure yours:

```bash
./test/runner.zsh performance/performance_test.zsh -v
```

## Documentation

### Core Components

| Component                              | Description                      |
| -------------------------------------- | -------------------------------- |
| [Neovim](src/neovim/README.md)         | 50+ plugins, LSP, AI integration |
| [Zsh](src/zsh/README.md)               | Zinit, completions, prompt       |
| [Git](src/git/README.md)               | SSH signing, delta, hooks        |
| [Scripts](src/scripts/README.md)       | fixy, theme, update, utilities   |
| [Setup](src/setup/README.md)           | Installation, platform detection |
| [Themes](src/theme/README.md)          | TokyoNight and 16 more, app sync |

### Guides

| Guide                                  | Description            |
| -------------------------------------- | ---------------------- |
| [Quick Start](doc/setup/README.md)     | Get up and running     |
| [Customization](doc/guides/README.md)  | Make it yours          |
| [Usage Reference](doc/usage/README.md) | Commands & keybindings |

### Development

| Resource                                 | Description         |
| ---------------------------------------- | ------------------- |
| [Language Tools](src/language/README.md) | Formatters, linters |
| [Testing](test/README.md)                | Test infrastructure |
| [CI/CD](.github/workflows/README.md)     | GitHub Actions      |

## Uninstall / Reset

```bash
./src/setup/uninstall.sh             # Remove symlinks only
./src/setup/uninstall.sh --restore   # Also put the newest backup of each file back
./src/setup/uninstall.sh --purge     # Also delete generated files: themes, caches, logs
./src/setup/uninstall.sh --full      # Also delete the repository, after a confirmation
./src/setup/uninstall.sh --dry-run   # Preview changes, with any of the above
```

`--full` stops if the repository, or the private one inside it, has uncommitted, stashed or unpushed
work. `--force` deletes it anyway, and `--yes` skips the confirmation.

Backups are at `~/.dotfiles.backups/`, and every option keeps them.

## Contributing

Bug fixes and improvements welcome. These are personal dotfiles, so features may be declined if they don't fit my workflow.

## License

MIT - See [LICENSE](LICENSE) for details.

---

<div align="center">
  <i>
    The Shell. A digital frontier.<br>
    I tried to picture clusters of information as they moved through the text buffer.<br>
    What did they look like? Scripts, macro-cycles?<br>
    Were the pipelines like freeways?<br>
    I kept dreaming of a world I thought I'd never see.<br>
    And then, one day... <b>I typed Vim.</b>
  </i>
  <br>
  — <a href="https://www.goodreads.com/quotes/513459-the-grid-a-digital-frontier-i-tried-to-picture-clusters">Kevin Flynn</a>, probably
</div>
