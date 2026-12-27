# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Linting Tools

When checking code for errors, always use these tools in order:

**Lua files:**

1. `luac -p <file>` - Syntax validation (catches parse errors only)
2. `stylua --check --config-path src/language/stylua.toml <file>` - Formatting validation (2-space indent, no tabs)
3. For semantic errors (unused variables, wrong API usage, type mismatches), these CLI tools won't help. Ask the user to check lua_ls diagnostics in Neovim, or test the code by running it.

**Important Lua gotchas CLI tools won't catch:**

- `vim.defer_fn()` returns a libuv timer userdata, stop with `timer:stop(); timer:close()` NOT `vim.fn.timer_stop()`
- `vim.fn.timer_start()` returns a number ID, stop with `vim.fn.timer_stop(id)`
- Unused variables (lua_ls catches these)
- Wrong function signatures
- Overriding vim API functions triggers `duplicate-set-field` - use `---@diagnostic disable-next-line: duplicate-set-field`

**When to suppress vs fix lua_ls errors:**

- **Fix first**: Always try to fix the actual issue before suppressing
  - API changed? Update the code (e.g., which-key v3 deprecates `register()` in favor of `add()`)
  - Deprecated function? Use the replacement
  - Wrong usage? Fix the code
- **Suppress only when**: The code is correct but lua_ls can't verify it
  - Type inference limitations: `vim.iter(wins):map(function(win) ... end)` - lua_ls loses the type of `win`
  - Missing/wrong type definitions: Some plugins (conform.nvim, etc.) have incorrect annotations
  - Intentional overrides: `vim.notify = function()` requires `duplicate-set-field`
- **CRITICAL - Always Google/WebSearch first**: Before ANY suppression, you MUST use WebSearch to verify the plugin/API documentation. Every single time. No exceptions. You could be wrong - suppression might hide a real bug or outdated API usage. Search for "<plugin> setup arguments" or "<function> signature" to verify.
- **Always add a comment** explaining why suppression is necessary

**Shell scripts (zsh/bash):**

1. `zsh -n <file>` or `bash -n <file>` - Syntax validation
2. `shellcheck <file>` - Static analysis (note: shellcheck doesn't support zsh, only sh/bash)

**Python files:**

1. `ruff check --config src/language/ruff.toml <file>` - Linting (catches most issues)
2. `ruff format --check --config src/language/ruff.toml <file>` - Formatting

**Always run stylua on Lua files after making changes** - the codebase uses 2-space indentation.

## Code Style Preferences

**Line Length**: 100 characters maximum (modern preference over traditional 80 characters)

- All formatters and linters are configured for 100-character line length
- This applies to all languages: Python, C/C++, Lua, JavaScript/TypeScript, Shell, etc.
- Rationale: Modern monitors support wider lines, improves readability for complex expressions
- Default in most style guides was 80 (terminal width from 1970s hardware)

## Important: README Documentation

**ALWAYS read the README.md file in any directory before performing actions in that directory.** Most directories contain a README that documents:

- Directory purpose and structure
- Configuration details
- Usage patterns
- Integration points
- Best practices specific to that component

When making changes to any directory, **update its README.md** to reflect those changes.

## Repository Overview

This is a comprehensive dotfiles repository serving dual purposes:

1. **Personal configuration management** - Complete development environment with enterprise-level testing
2. **Web publishing** - GitHub Pages site; the tracked `CNAME` sets its domain, `dotfiles.starikov.io`

## Key Commands

### Setup and Installation

```bash
# Unified setup script with different modes
./src/setup/install.sh           # Full installation (interactive, auto-detects platform)
./src/setup/install.sh --core    # Core packages only
./src/setup/install.sh --symlinks # Just create symlinks

# Create symlinks for all dotfiles
./src/setup/symlinks.sh

# System maintenance and updates
./src/setup/update.sh   # Update all packages, plugins, and tools (alias: update)
```

### Testing

```bash
# Main test runner with comprehensive test suite
./test/runner.zsh            # Run standard test suite (unit + functional)
./test/runner.zsh --quick    # Unit tests only
./test/runner.zsh --unit     # Unit tests only
./test/runner.zsh --functional    # Functional tests
./test/runner.zsh --integration   # Integration tests
./test/runner.zsh --performance   # Performance regression tests
./test/runner.zsh --workflows     # GitHub Actions workflow validation
./test/runner.zsh --full     # unit + functional + integration + perf + workflows
./test/runner.zsh --all      # Full + smoke + e2e + security + stress
./test/runner.zsh -j N       # Run up to N test files at the same time

# Run specific test files
./test/runner.zsh unit/nvim/init_zsh_test.zsh   # Single unit test
./test/runner.zsh functional/nvim           # All Neovim functional tests
./test/runner.zsh integration/setup         # Setup integration tests
./test/runner.zsh unit/framework            # The runner, the test helpers and the tmux guard

# Download every Neovim plugin at its pinned commit; no option includes this one
NETWORK_TESTS=1 ./test/runner.zsh functional/optional_plugin_test.zsh

# The Python tests of cortex, which the unit tests also start where the packages are installed
(cd src/cortex && python3 -m pytest tests -q -p no:cacheprovider)
```

Read "Tests and tmux" in `test/README.md` before you write or run a test that uses tmux: a wrong
socket reaches the live server.

Read the exit status of the runner itself: behind a pipe (`| tail`) it is the status of the last
command. A test file that ends with status 77 counts as skipped.

A test never works in the real home directory. One for `src/setup` runs the script in the sandbox
of `test/lib/install_sandbox.zsh`, and one that starts Neovim uses `test/lib/nvim_sandbox.zsh`.
Without them, a test has replaced the live `~/.config/nvim` link. `test/lib/README.md` lists the
helpers, and a test file that defines its own copy of one fails `./test/runner.zsh unit/framework`.

In the shell of Claude Code, `cat` is bat, `ls` is eza and `ps` is procs: `src/zsh/aliases.zsh`
sets them. Call `/bin/cat`, `command ls` and `/bin/ps` where the exact output counts.

### Linting and Code Quality

```bash
# Universal code formatter with config-based priority queue
./src/scripts/fixy [file]   # Auto-detect language and format

# Shell scripts: most of them, .sh files too, are for zsh, which ShellCheck cannot read
zsh -n <file>
shellcheck <file>           # Only sh and bash scripts

# Lua and Python: a checkout outside the home directory finds the configs only by name
stylua --check --config-path src/language/stylua.toml src/neovim
ruff format --config src/language/ruff.toml src
ruff check --config src/language/ruff.toml src
```

### Theme Management

```bash
# Switch themes based on macOS appearance (light/dark mode)
./src/theme/switch-theme.sh --auto

# The same script under a short name (src/scripts/theme)
theme           # Interactive picker (follows the appearance without a terminal or fzf)
theme --auto    # Light or dark default, from the macOS appearance
theme day       # TokyoNight Day (light)
theme night     # TokyoNight Night (dark)
theme moon      # TokyoNight Moon (dark variant)
theme storm     # TokyoNight Storm (dark variant)
```

### Development Workflow

```bash
# Start tmux session with tmuxinator (templates in private repo)
tmuxinator list           # Names of the templates
tmuxinator start ai       # AI development session

# Edit configurations
nvim ~/.config/nvim/init.lua

# Utility scripts
scratchpad              # Create temporary file for quick editing
fetch-quotes           # Fetch inspirational quotes
tmux-utils battery     # Check battery status
tmux-utils cpu         # Check CPU usage

# AI-powered local development with Cortex (via pyenv)
cortex chat            # Chat with the current local model
cortex status          # Show the current model and the servers that run
cortex model <model>   # Switch AI model
```

## Repository Statistics

### Actual Metrics

- **51 Neovim plugins** managed by lazy.nvim (per `src/neovim/lazy-lock.json`)
- **4 Zsh plugins** via Zinit (fast-syntax-highlighting, autosuggestions, completions, zsh-z)
- **0 tmux plugins** (pure configuration, no TPM - simpler and faster)
- **Test files**: every `*.zsh` in the category directories of `test/`, and `test/security_test.zsh`. The container scripts `test/e2e/runner.zsh` and `test/e2e/docker-e2e-test.zsh` are not tests that the runner starts. The runner prints how many files each category has.
- **16 utility scripts** in `src/scripts/` (excluding common.sh, the shared shim)
- **8 language configs** in `src/language/` (ruff.toml, stylua.toml, .clang-format, clangd_config.yaml, isort.cfg, latexmkrc, markdownlint.json, pyproject.toml)
- **4 TokyoNight theme variants** (day, night, moon, storm) plus 16 other theme families (atomone, aurora, ayu, catppuccin, dracula, embark, github, iceberg, material, monokai, monokaiclassic, nightowl, nord, onedarkpro, shadesofpurple, synthwave84)
- **6 zsh library modules** in `src/lib/` (colors, config, die, installer, logging, utils) plus the two loaders `init.zsh`/`lib.zsh` — 8 `.zsh` files total (array/cli/hash/json/types/yaml were removed in the April audit; callstack/help/math/ssh/textwrap/unit were removed in the May follow-up audit, all as unused-in-zsh code)
- **20+ languages** with full LSP support

## High-Level Architecture

### Directory Organization

```
~/.dotfiles/
├── src/                    # Source configurations (actual dotfiles)
│   ├── language/          # Language-specific configurations
│   │   ├── .clang-format  # C/C++ formatter
│   │   ├── clangd_config.yaml # C/C++ language server
│   │   ├── isort.cfg      # Python import sorting
│   │   ├── latexmkrc      # LaTeX build configuration
│   │   ├── markdownlint.json # Markdown linter
│   │   ├── pyproject.toml # Python project config
│   │   ├── ruff.toml      # Python linter/formatter
│   │   └── stylua.toml    # Lua formatter
│   ├── neovim/            # Neovim configuration (flat structure)
│   │   ├── init.lua       # Entry point with path detection
│   │   ├── *.lua          # Config modules (plugins, commands, etc.)
│   │   └── snippets/      # Language-specific snippets
│   ├── setup/             # Installation and setup scripts
│   ├── scripts/           # Utility and maintenance scripts
│   ├── theme/    # Dynamic theme switching system
│   ├── zsh/               # Zsh configuration with Zinit
│   └── git/               # Git configuration and hooks
├── test/                  # 4-level test infrastructure
├── config/                # Tool configurations (fixy.json)
├── .dotfiles.private/     # Private gitignored clone (work configs; not a submodule)
└── .github/workflows/     # CI/CD pipeline (6 workflows)
```

### Core Architectural Patterns

**1. Symlink Strategy**

- All configurations live in `/src/` and are symlinked to proper locations
- `symlinks.sh` creates all necessary links with backup functionality
- Always edit files in `/src/`, never the symlinked versions

**2. Private Repository Integration**

- `.dotfiles.private/` is a **gitignored nested clone** (NOT a git submodule — `styleguide` is the only submodule; never run submodule operations on the private dir)
- Contains: Google/Garmin detection, tmuxinator templates, sensitive settings
- Work overrides loaded conditionally in Neovim and shell configs
- It has its own tests and CI: `(cd .dotfiles.private && ./test/runner.zsh)`
- Spell files stored in private repo: `~/.dotfiles/.dotfiles.private/config/spell/`

**3. Theme System Architecture**

- Atomic switching across all applications (Alacritty, tmux, Neovim, WezTerm, Starship)
- macOS appearance detection via `defaults read -g AppleInterfaceStyle`
- Configuration generation in `~/.config/` directories
- Crash-proof with proper locking mechanisms
- tmux session reloading handled automatically

**4. Testing Infrastructure**

```
Test Levels:
- Unit: Configuration validation
- Functional: Plugin functionality
- Integration: Multi-component
- Performance: Regression tests

Test Categories:
- Configuration validation
- Plugin functionality (Telescope, Gitsigns, Treesitter)
- Performance (limits and typical times: `test/performance/README.md`)
- Memory leak detection
- Real-world workflows
```

**5. Universal Code Formatter (fixy)**

- Priority-based formatter selection from `/config/fixy.json`
- 20+ language support with automatic fallback
- Parallel processing with CPU core detection
- Normalizations: whitespace, tabs, smart quotes, keep-sorted

**6. CI/CD Pipeline**

- Multi-OS testing (Ubuntu, macOS on Apple silicon, Arch Linux in Docker)
- Security scanning with Gitleaks over the whole history
- Quality checks: shell syntax, whether shfmt can read the scripts, StyLua, Ruff, taplo,
  markdownlint, actionlint, and ShellCheck on the workflow steps and the bash scripts (it cannot
  read zsh)
- Automated dependency updates via Dependabot
- GitHub Pages deployment for web publishing

### Neovim Configuration Architecture

**Module Structure:**

```
src/neovim/
├── core/           # Performance tuning, options, globals
├── keymaps/        # Categorized key bindings
├── plugins/        # Settings of the larger plugins
├── snippets/       # Language-specific snippets
├── init.lua        # Entry point
├── plugins.lua     # Plugin specifications
└── *.lua           # Other config modules
```

**Key Features:**

- Needs Neovim 0.12 or newer; an older one gets an error message and only the basic options
- Modern Lua configuration with lazy.nvim
- Work-specific overrides loaded conditionally
- AI integration: CodeCompanion (MLX on macOS, Ollama on Linux) and Minuet (Ollama or Claude), neither on work machines
- Ultra-fast completion with blink.cmp
- Production-ready auto-formatter with silent operation
- Dynamic path detection for dotfiles or standard location

### Integration Points

**Theme Synchronization:**

- Zsh sources `~/.config/theme/current-theme.sh` at startup, and again at the next prompt after a switch
- Neovim reads `~/.config/theme/current-theme.sh` at startup, and again whenever the file changes
- tmux loads `~/.config/tmux/theme.conf`
- Alacritty imports `~/.config/alacritty/theme.toml`

**Performance Standards:**

`./test/runner.zsh performance/performance_test.zsh -v` measures these and checks the limits. Times
on an M1 Max that was busy with other work (load average 6 to 7), December 2026:

- Neovim startup: ~70ms, with a Lua file ~115ms (limits: 225ms and 300ms)
- Loading six plugins on first use: ~60ms (limit: 250ms)
- Zsh startup with warm caches: ~95ms (limit: 200ms)
- Theme switch, without the reload of running applications: ~140ms (limit: 750ms)
- tmux status line, nothing cached: ~65ms (limit: 250ms)
- `fixy --help`, which is the time before a formatter starts: ~25ms (limit: 200ms)
- Neovim memory with a Lua file open, without the language server: ~25MB (limit: 100MB)

## Critical Behavioral Notes

**Language Configurations**: All language-specific configs are in `/src/language/`. References in symlinks.sh, fixy, and CI workflows have been updated accordingly.

**Spell Files**: Neovim spell files are configured to load from `~/.dotfiles/.dotfiles.private/config/spell/` directly via `spellfile` option in `options.lua`. No symlinks needed.

**Testing Before Commits**: Run `./test/runner.zsh --quick` before committing. For major changes, use `./test/runner.zsh --full`.

**Zsh Library (`src/lib/`)**: Before implementing shell utility functions, check the library first. The four core modules (colors, utils, logging, die) are auto-loaded by `init.zsh`; the rest are opt-in via `lib_load <name>`:

```bash
# Available modules:
ls src/lib/*.zsh
# Core (auto-loaded by init.zsh):
# colors.zsh   - Terminal colors, $RED, $GREEN, colorize(); all empty with NO_COLOR=1
# utils.zsh    - is_macos(), is_linux(), command_exists(), is_numeric(), cpu_cores()
# logging.zsh  - LOG, INFO, WARN, ERROR, DEBUG functions
# die.zsh      - die(), warn(), named exit codes in EXIT_CODES
#
# Opt-in (lib_load <name>):
# config.zsh    - JSON config reader (used by install scripts)
# installer.zsh - Download/install helpers driven by config/urls.json
#                 (used heavily by src/setup/install.sh)
#
# REMOVED in the production-readiness audit (broken-in-zsh + unused):
#   April: array.zsh, hash.zsh, cli.zsh, json.zsh, types.zsh, yaml.zsh
#   May:   callstack.zsh, help.zsh, math.zsh, ssh.zsh, textwrap.zsh, unit.zsh
```

**When writing new shell scripts:**

1. Source the library: `source "${0:A:h}/../lib/init.zsh"` (from src/scripts/)
2. Use library functions instead of reimplementing (e.g., `command_exists` not `command -v`)
3. Add new common utilities to the appropriate library module, together with a caller:
   `test/unit/lib/callers_test.zsh` fails for a library function that nothing in `src/` uses
4. Colors are exported: `$RED`, `$GREEN`, `$YELLOW`, `$BLUE`, `$CYAN`, `$BOLD`, `$NC`

**CI/Presubmit Checks for Major Refactors**: When doing significant refactoring (moving files, renaming modules, changing plugin configs), always verify CI passes after pushing:

```bash
# Push and watch CI
git push && cd ~/.dotfiles && gh run list --limit 4  # Check workflows started
gh run watch <run-id> --exit-status                   # Watch specific workflow
```

**Known CI-Breaking Patterns** (learned from experience):

- **nvim-treesitter**: Uses `require("nvim-treesitter")` NOT `require("nvim-treesitter.configs")` (deprecated)
- **lazy.nvim `missing = true`**: Causes plugin auto-install which times out in Docker e2e tests (10s limit)
- **LuaSnip jsregexp build**: Native compilation times out in CI Docker containers - keep build step disabled
- **Lua module naming**: Don't name files `debug.lua` - conflicts with Lua's built-in `debug` module
- **File moves/renames**: Update ALL `require()` paths when moving Lua modules
- **`timeout` in a test**: on `ubuntu-latest` it is the one of uutils, which reports 124 or 125 when it gets a signal itself. Pass `--preserve-status` where the test reads the status of the command
- **Open files**: a CI runner allows few (macOS: 256), so a test must not open thousands at once, as `: >{1..20000}` does in zsh
- **Output on a pty**: macOS throws it away about half a second after the program has ended. A test that reads a `zpty` terminal later than that loses it on a busy runner (`test/README.md`)
- **Headless Neovim**: tests set `CI`, and with it the config downloads no matcher for blink.cmp. `VeryLazy` never fires without a UI, so Mason and the like are not loaded there
- **A cancelled macOS job** is a shortage of runners at GitHub, not a failure: `gh run rerun <run-id> --failed`
- **The job "stress and workflow tests"** of `e2e.yml` runs only on its schedule and for `gh workflow run e2e.yml`

**Code Formatting**: Always use `./src/scripts/fixy` instead of individual formatters. It uses the priority system defined in `/config/fixy.json`. The exception is the Python code that CI checks with ruff (`src/cortex`, `src/scripts/wifi-debug` and `test/unit/scripts/wifi_debug_checks.py`): fixy formats Python with yapf and isort first. Use `ruff check --select I --fix --config src/language/ruff.toml <path>` and `ruff format --config src/language/ruff.toml <path>` there.

**Private Repository**: Check for existence of `.dotfiles.private` before accessing work-specific configurations:

```bash
[ -d "$HOME/.dotfiles/.dotfiles.private" ] && echo "Private repo exists"
```

**Theme Changes**: When modifying theme code, test all four TokyoNight variants. The system handles tmux reloading automatically.

**Git Commits**: The pre-commit hook runs Gitleaks on the staged files with the repo's `.gitleaks.toml`, which extends the Gitleaks default rules. Its rule `dotfiles-assigned-key` is also in the `.gitleaks.toml` of the private repo, where a test compares the two: change both in the same step.

**Git File Operations**: Always use `git mv`, `git rm`, etc. instead of plain `mv`, `rm` to preserve git history and make changes easier to track.

**Neovim Debugging**:

```bash
nvim --startuptime /tmp/startup.log   # Profile startup
nvim -V9 /tmp/nvim.log                # Verbose logging
:checkhealth                          # Inside Neovim
:Lazy profile                         # Plugin loading times
```

## Common Fixes and Solutions

### Zsh vim mode recursion error

Fixed by deleting any existing `zle-keymap-select` widget before Starship initializes (some plugins create the same widget Starship wants to install) — see the block just above `starship init` in `src/zsh/zshrc`. After Starship initializes, the widget is REPLACED (never wrapped — wrapping is what recursed) with a leaf function that also sets the vi-mode cursor shape (beam insert / block normal) and calls `zle reset-prompt`, matching Starship's original widget body.

### Theme switching issues

- Check the log: `${XDG_CACHE_HOME:-$HOME/.cache}/theme/theme-switch.log` (the lock file next to it always exists and never needs removing)
- Verify apps are running
- Re-run `theme <name>` — it reapplies even when the theme is already current (there is no `--force` flag)

### Formatter not working

- Verify formatter installed: `which <formatter>`
- Check fixy.json config: `/config/fixy.json`
- Test with dry-run: `fixy --dry-run file`

## Script Aliases and Shortcuts

Many scripts have shorter aliases defined in `src/zsh/aliases.zsh`:

- `update` → `src/setup/update.sh`
- `gs` → git status
- `ga` → git add
- `gc` → git commit
- `gp` → git push

## Style Guide Reference

The style guides are included as a submodule at `/Users/starikov/.dotfiles/styleguide/`. These should be consulted before any code refactoring or commits. We follow industry-standard style guides for consistency and readability.

### Style Guide Locations

#### Primary Language Guides

- **Python**: `styleguide/pyguide.md` (100 chars modern preference, 4-space indent)
  - Linter config: `styleguide/pylintrc`
  - Vim config: `styleguide/google_python_style.vim`
- **C++**: `styleguide/cppguide.md` (100 chars modern preference, 2-space indent)
  - Eclipse: `styleguide/eclipse-cpp-google-style.xml`
  - Emacs: `styleguide/google-c-style.el`
- **Shell/Bash**: `styleguide/shellguide.md` (100 chars modern preference, 2-space indent)
- **JavaScript**: `styleguide/jsguide.md` (deprecated, use TypeScript)
- **TypeScript**: `styleguide/tsguide.md` (100 chars modern preference, 2-space indent)
- **Java**: `styleguide/javaguide.md`
- **Go**: `styleguide/go/guide.md` (no line limit, tabs)
  - Best practices: `styleguide/go/best-practices.md`
  - Decisions: `styleguide/go/decisions.md`

#### Additional Languages

- **HTML/CSS**: `styleguide/htmlcssguide.md`
- **Objective-C**: `styleguide/objcguide.md`
- **R**: `styleguide/Rguide.md`
- **Lisp**: `styleguide/lispguide.md`
- **Vimscript**: `styleguide/vimscriptguide.md`
- **XML**: `styleguide/xmlguide.md`
- **JSON**: `styleguide/jsoncguide.md`
- **C#**: `styleguide/csharpguide.md`

#### Documentation Style

- **Docs**: `styleguide/docguide/style.md`
- **READMEs**: `styleguide/docguide/READMEs.md`
- **Best Practices**: `styleguide/docguide/best_practices.md`

### Configured Style Settings

All formatters and linters in this repository are configured to follow Google style:

#### Python

- Line length: 100 characters (modern preference)
- Indentation: 4 spaces
- Formatter priority: yapf → ruff → black
- Import sorting: isort with profile configured
- Config: `src/language/ruff.toml`
- Style reference: https://google.github.io/styleguide/pyguide.html

#### C/C++

- Line length: 100 characters (modern preference)
- Indentation: 2 spaces
- Base style: Industry standard (via clang-format)
- Config: `src/language/.clang-format`
- Style reference: https://google.github.io/styleguide/cppguide.html

#### Lua

- Line length: 100 characters (modern preference)
- Indentation: 2 spaces
- Quote style: Double quotes preferred
- Config: `src/language/stylua.toml`

#### Shell Scripts

- Line length: 100 characters (modern preference)
- Indentation: 2 spaces (via shfmt)
- Always use `#!/usr/bin/env zsh` or `#!/bin/bash`
- Style reference: https://google.github.io/styleguide/shellguide.html

#### JavaScript/TypeScript

- Line length: 100 characters (modern preference)
- Indentation: 2 spaces
- Trailing commas: ES5 style
- Arrow parens: Always
- Config: Prettier in `config/fixy.json`

### Pre-commit Checklist

Before committing code changes:

1. Check the relevant style guide in `styleguide/` directory
2. Run `./src/scripts/fixy` on modified files
3. Run `./test/runner.zsh --quick` to verify configurations
4. Ensure line lengths comply (100 characters for all languages except Go)
5. Verify proper indentation (2 spaces for most, 4 for Python, tabs for Go)
6. Run `zsh -n` for zsh scripts and `shellcheck` for sh and bash scripts
7. Run `ruff check` for Python files
