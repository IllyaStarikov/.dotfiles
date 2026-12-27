# /src - Source Configuration Files

> **The heart of the dotfiles** - All configuration files that get symlinked to their proper locations

This directory contains the actual dotfiles, scripts, and configurations that make up the development environment. Everything here is symlinked to appropriate system locations by the setup scripts.

## 📁 Directory Structure

```
src/
├── alacritty.toml         # Alacritty terminal configuration
├── editorconfig           # Universal editor configuration
├── i3_config              # i3 window manager (Linux)
├── ripgreprc              # Ripgrep search configuration
├── tmux.conf              # Tmux terminal multiplexer
├── cortex/                # Cortex, the local AI assistant (Python)
├── git/                   # Git configuration and hooks
├── kitty/                 # Kitty terminal emulator
├── language/              # Language-specific configs
├── lib/                   # Zsh library that the scripts share
├── neovim/                # Neovim editor
├── scripts/               # Utility scripts
├── setup/                 # Installation scripts
├── theme/                 # Dynamic theme system
├── wezterm/               # WezTerm terminal
└── zsh/                   # Zsh shell configuration
```

## 🔧 Configuration Files

### Terminal Emulators

**alacritty.toml** - GPU-accelerated terminal

- Font: JetBrainsMono Nerd Font
- Dynamic theme switching via imports
- Custom key bindings
- Option works as Alt on macOS

**kitty/** - Fast, feature-rich terminal

- GPU rendering
- Ligature support
- Image protocol
- Splits (`Cmd+D`, `Cmd+Shift+D`) and further layouts (`Cmd+L`)

**wezterm/** - Lua-configurable terminal

- Cross-platform
- Multiplexing support
- GPU acceleration
- Dynamic configuration

### Shell & Multiplexer

**tmux.conf** - Terminal multiplexer

- Prefix: `Ctrl-a` (screen-like)
- Vi-mode navigation
- Smart pane switching
- Status bar with system stats
- Theme integration

**zsh/** - Z shell configuration

- Zinit plugin manager (turbo mode)
- Starship prompt
- Aliases
- Vi mode with visual feedback
- Smart completions

### Development Tools

**neovim/** - Modern text editor

- Plugins managed by lazy.nvim
- LSP for 20+ languages
- AI integration (CodeCompanion, Minuet)
- Blink.cmp for ultra-fast completion
- Custom snippets per language

**git/** - Version control

- Global configuration
- Aliases
- Delta for diffs
- Commits signed with an SSH key
- Pre-commit hooks
- Gitleaks integration

### Package Management

**`config/packages.json`** drives installs from `src/setup/install.sh`:

- Core tools: git, tmux, neovim
- Modern CLI: eza, bat, fd, ripgrep
- Development: node, python, rust, go
- Fonts: Nerd Fonts collection

### Language Support

**language/** - Language-specific configurations

- `.clang-format` - C/C++ formatting
- `clangd_config.yaml` - C/C++ LSP
- `latexmkrc` - LaTeX compilation
- `markdownlint.json` - Markdown linting
- `isort.cfg` - Python import sorting
- `pyproject.toml` - Black formatter
- `ruff.toml` - Python formatting/linting
- `stylua.toml` - Lua formatting

### Search & Security

**ripgreprc** - Fast search configuration

- Smart case sensitivity
- Hidden file searching
- Custom type definitions
- Ignore patterns

**Gitleaks** - Secret detection, configured in `.gitleaks.toml` at the root of the repository

- The default rules of Gitleaks, and one for assigned keys, tokens and passwords that they miss
- Exempts no path of its own; a `gitleaks:allow` comment on a line marks a single false positive
- Runs in the pre-commit hook

**editorconfig** - Universal editor settings

- Consistent indentation
- Line endings
- Charset settings
- The default for every project that has no `.editorconfig` of its own

## 📂 Key Subdirectories

### /git

Version control configuration and utilities:

- `gitconfig` - User settings and aliases
- `gitignore` - Global ignore patterns
- `gitmessage` - Commit template
- `install-git-hooks` - Hook installer
- `pre-commit-hook` - Gitleaks secret scan
- `setup-git-signing` - Commit signing with an SSH key

### /neovim

Modern Neovim configuration:

- `init.lua` - Entry point with path detection
- `core/` - Core modules (options, performance, backup)
- `keymaps/` - Organized key bindings
- `plugins/` - Plugin specifications (lazy.nvim)
- `snippets/` - Language-specific snippets
- `lsp.lua`, `ui.lua`, `utils.lua` - Root-level modules
- Work overrides loaded from private repo

### /scripts

Utility scripts for productivity:

- `fixy` - Universal code formatter (20+ languages)
- `theme` - Quick theme switcher
- `tmux-utils` - Status bar utilities
- `scratchpad` - Temp file editor
- `extract` - Archive extractor
- `fetch-quotes` - Inspiration fetcher

### /setup

Installation and configuration:

- `install.sh` - Main installer (interactive, platform-aware)
- `symlinks.sh` - Dotfile linking
- `update.sh` - System maintenance and updates
- `uninstall.sh` - Clean removal with backup restore

### /theme

Dynamic theme synchronization:

- `switch-theme.sh` - Main switcher
- `generate-theme.sh`, `regenerate-all.sh` - Build the theme files from `templates/`
- `validate-themes.sh` - Checks that every theme is complete and readable
- `check-contrast.lua` - The contrast rules that `validate-themes.sh` applies
- `tokyonight/` and the other families - One directory per variant, such as `tokyonight/day/`
- Syncs: Alacritty, WezTerm, Kitty, tmux, Neovim, Starship, bat, delta
- < 500ms switching time

### /zsh

Shell configuration:

- `aliases.zsh` - Command shortcuts
- `zshenv` - Environment variables
- `zshrc` - Main configuration
- `completions/` - Completions for the repository's own commands

The Starship prompt is configured by the theme system, which writes `~/.config/starship.toml`.

## 🔗 Symlink Mapping

`setup/symlinks.sh` links these files. `setup/symlinks.sh --dry-run` prints the links that it would
make.

```bash
# Terminal configs
src/alacritty.toml    → ~/.config/alacritty/alacritty.toml
src/kitty/            → ~/.config/kitty/
src/wezterm/          → ~/.config/wezterm/
src/i3_config         → ~/.config/i3/config   (Linux only)

# Shell configs
src/zsh/zshrc         → ~/.zshrc
src/zsh/zshenv        → ~/.zshenv
src/tmux.conf         → ~/.tmux.conf
src/ripgreprc         → ~/.ripgreprc
src/scripts/*         → ~/.local/bin/

# Editor configs
src/neovim/           → ~/.config/nvim/
src/editorconfig      → ~/.editorconfig

# Git configs
src/git/gitconfig     → ~/.gitconfig
src/git/gitignore     → ~/.gitignore
src/git/gitmessage    → ~/.gitmessage

# Language configs
src/language/.clang-format      → ~/.clang-format
src/language/clangd_config.yaml → ~/Library/Preferences/clangd/config.yaml   (macOS only)
src/language/clangd_config.yaml → ~/.config/clangd/config.yaml   (Linux only)
src/language/isort.cfg          → ~/.isort.cfg
src/language/latexmkrc          → ~/.latexmkrc
src/language/markdownlint.json  → ~/.markdownlintrc
src/language/pyproject.toml     → ~/.config/black
src/language/ruff.toml          → ~/.ruff.toml
```

## 💡 Usage Guidelines

### Daily Workflow

```bash
# Edit configurations (always in src/)
nvim ~/.dotfiles/src/neovim/init.lua
nvim ~/.dotfiles/src/zsh/aliases.zsh

# Changes reflect immediately via symlinks
# No re-linking needed
```

### Adding New Dotfiles

1. Create file in `src/` directory
2. Add symlink logic to `setup/symlinks.sh`
3. Run `./src/setup/symlinks.sh` to create link
4. Test the configuration
5. Commit changes

### Best Practices

- ✅ Always edit files in `src/`, never symlinked versions
- ✅ Test changes immediately after editing
- ✅ Run `./test/runner.zsh --quick` before committing
- ✅ Keep related configs together
- ✅ Document inline with comments
- ✅ No secrets in configs (use env vars)

## 🧪 Testing

Validate configuration changes:

```bash
# Quick smoke test
./test/runner.zsh --quick

# Test specific component
./test/runner.zsh unit/nvim

# Full test suite
./test/runner.zsh --full
```

## 🔒 Security

- Pre-commit hooks scan for secrets
- Private configs in a separate repository, cloned to the ignored `.dotfiles.private/`
- Commits signed with an SSH key
- No sensitive data in configs

## 📚 Related Documentation

- [Setup Guide](setup/README.md) - Installation instructions
- [Scripts Reference](scripts/README.md) - Utility script docs
- [Neovim Config](neovim/README.md) - Editor setup
- [Theme System](theme/README.md) - Theme switching
- [Git Config](git/README.md) - Version control setup
- [Language Configs](language/README.md) - Language support
- [Main README](../README.md) - Repository overview
