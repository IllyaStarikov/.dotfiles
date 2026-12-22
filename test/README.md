# Dotfiles Test Suite

A focused, signal-driven test suite for validating dotfiles functionality.

## Quick Start

```bash
# Run all tests
./test/runner.zsh

# Run with debug output
./test/runner.zsh --debug

# Run in CI mode
CI=1 ./test/runner.zsh

# Run quick tests only
./test/runner.zsh --quick

# Run one file, a directory, or everything whose path contains some text
./test/runner.zsh unit/nvim/init_zsh_test.zsh
./test/runner.zsh unit/nvim
./test/runner.zsh integration/setup
./test/runner.zsh '*_zsh_test.zsh'
```

A test can be named by its path below `test/`, by any existing absolute or
relative path, by part of its path, or with a quoted glob. Several names are
combined. Every category is searched unless a category (`--unit`) or a level
(`--quick`) is given. A name that matches nothing is an error, and so is an
unknown option.

## Test Philosophy

This test suite focuses on **meaningful signal** rather than exhaustive coverage. Each test should answer a specific question about the health of the dotfiles setup:

1. **Does it work?** - Core functionality tests
2. **Is it fast?** - Performance regression tests
3. **Is it correct?** - Configuration validation
4. **Will it deploy?** - Integration tests

## Test Categories

### Core Validation (Must Pass)

- **Essential files exist** - Verifies core configuration files are present
- **Neovim configuration loads** - Ensures Neovim starts without errors
- **Shell scripts syntax** - Validates all shell scripts have correct syntax
- **Language configurations** - Checks formatter/linter configs are present

### Integration Tests (Should Pass)

- **Theme switcher** - Validates theme switching functionality
- **Symlinks integrity** - Ensures symlink script would create proper links
- **Critical commands** - Tests availability of custom commands (fixy, theme)
- **Git hooks** - Verifies git security hooks are configured

### Performance Tests (Nice to Pass)

- **Neovim startup** - Measures and validates startup time (<300ms excellent, <500ms acceptable)

## Test Artifacts

Test results are logged to standard output with color-coded status:

- **Green** - Tests passed
- **Red** - Tests failed
- **Yellow** - Warnings or skipped tests

## Architecture

```
test/
├── runner.zsh          # Main test runner (Zsh)
├── security_test.zsh   # Security vulnerability scanning
├── e2e/                # Docker-based end-to-end tests
├── examples/           # Reference/example tests
├── functional/         # Functional tests (< 30s)
├── integration/        # Integration tests (< 60s)
├── lib/                # Test framework and helpers
├── performance/        # Performance regression tests
├── smoke/              # Quick validation tests (smoke + regression)
├── stress/             # Edge case and extreme condition tests
├── unit/               # Unit tests (< 5s)
│   ├── framework/      # Tests of runner.zsh and lib/ themselves
│   ├── config/         # App configuration tests (kitty, wezterm, tmux, etc.)
│   ├── lib/            # Library function tests
│   ├── nvim/           # Neovim configuration tests
│   ├── scripts/        # Script tests (including git)
│   └── setup/          # Setup script tests
└── README.md           # This file
```

## Key Features

- **Fast** - Quick tests complete in <10 seconds
- **Comprehensive** - Unit, functional, integration, and performance tests
- **Debuggable** - Detailed error messages and logging
- **CI-Ready** - Runs in GitHub Actions on multiple platforms
- **Modular** - Easy to add new tests in appropriate category

## Exit Codes

- `0` - At least one test file ran and none failed
- `1` - A test file failed, or every selected file was skipped
- `2` - Usage error, or a selection that matches no test file

Failure propagation: the runner starts each test file through a wrapper that
reports the file's `pass`/`fail`/`skip` counts when the shell exits. A file with
a failed assertion fails whatever its exit status is, so an unconditional
`exit 0` or an EXIT trap of its own cannot hide the failure. Inside
`run_test_functions`, a `test_*` function returning non-zero is counted as a
failure even if it never calls `fail()`.

Skips: a file that cannot run at all calls `skip "reason"` and exits 77; it is
counted as skipped, not passed. Single checks skipped with `skip "reason"` inside
a file that runs are counted and listed at the end of the summary.

A file that defines `test_*` functions must call them, either itself or through
`run_test_functions`. `unit/framework/helpers_test.zsh` checks this.

Gotcha: `assert_x || assert_y` chains count a failure for every missed
alternative (each assert calls `fail()` internally before `||` moves on).
Put the alternative that actually matches first, or use a plain `if grep`
with an explicit `pass`/`fail`/`skip`.

Safety: test files that execute `install.sh`, `symlinks.sh`, `uninstall.sh`,
or `switch-theme.sh` MUST sandbox `HOME` (and `XDG_CONFIG_HOME` where read)
into `$TEST_TMP_DIR` first - never point them at the real home directory.
`symlinks.sh` deletes and recreates `~/.config/nvim` on real runs.

Before running `theme` or `switch-theme.sh`, call `sandbox_theme` (in
`lib/test_helpers.zsh`). Sandboxing `HOME` is not enough for these: they also
reload the running tmux server and recolor the terminal the tests run in.
`unit/config/theme_isolation_test.zsh` checks that nothing leaks; add any new
test file that switches themes to its list.

## Adding New Tests

Create a new test file in the appropriate category:

```bash
#!/usr/bin/env zsh
set -euo pipefail

# Source test framework
source "$TEST_DIR/lib/test_helpers.zsh"

describe "My Feature"

test_case "Feature should work"
if [[ condition ]]; then
    pass
else
    fail "Expected X but got Y"
fi
```

Make it executable and run via `runner.zsh`.

## Design Principles

1. **Signal over Coverage** - Test what matters, not everything
2. **Fast Feedback** - All tests should complete quickly
3. **Clear Failures** - Error messages should be actionable
4. **No Dependencies** - Use only Python stdlib
5. **Reproducible** - Tests should be deterministic

## Test Coverage

The suite includes:

- **77 test files** across all categories
- **Unit tests** for each script and configuration
- **Functional tests** for plugin functionality
- **Integration tests** for multi-component workflows
- **Performance benchmarks** with < 300ms Neovim startup target
- **Security scanning** with Gitleaks integration
