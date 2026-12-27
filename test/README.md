# Dotfiles Test Suite

A focused, signal-driven test suite for validating dotfiles functionality.

## Quick Start

```bash
# Run the unit and functional tests
./test/runner.zsh

# Run everything
./test/runner.zsh --all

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

## How the Runner Works

**Jobs.** Test files run one after the other. `-j N` runs up to N of them at the
same time, `--parallel` one per processor core. The output of a test is then
printed when it ends, in the same order as with one job. Performance and stress
tests always run alone. With `-v` and one job, output appears while a test runs.
On a busy machine, tests with a time limit can fail with more jobs.

**Failures.** For a failed test the runner prints every failed check with the
name of its test case, the last 20 lines of output, the path of the full output
and the command to run the test again. The directory of a failed test is kept,
everything else is removed at the end. `TEST_TMP_DIR` chooses where the runner
creates its directory (default `/tmp`); nothing else in there is touched.

**Interrupting.** Ctrl-C stops the running tests, prints the results so far and
exits with 130.

**Network.** `functional/optional_plugin_test.zsh` clones every Neovim plugin from
GitHub at the commit that `lazy-lock.json` pins, and nothing else: no plugin is
built or loaded. No option runs it, not even `--all`. Ask for it with a variable:

```bash
NETWORK_TESTS=1 ./test/runner.zsh functional/optional_plugin_test.zsh
```

### What a Test Can Rely On

Every test file gets a home of its own, so that it cannot reach the real one
whatever it runs:

| Variable | Value |
| --- | --- |
| `TEST_TMP_DIR` | An empty directory for the test, removed when it passes |
| `HOME` | An almost empty private home, outside `TEST_TMP_DIR` |
| `XDG_{CONFIG,CACHE,STATE,DATA}_HOME` | The usual directories in that home |
| `REAL_HOME` | The real home. Only for checks of the live machine; read only |
| `DOTFILES_DIR`, `TEST_DIR` | The checkout under test and its `test/` |
| `ZINIT_HOME` | The private view of the installed zinit, if there is one |
| `PYENV_ROOT` | The real pyenv, if there is one |
| `PATH` | Starts with `lib/guard`, whose `tmux` refuses the live server |
| `TMUX_TMPDIR` | Private, so the default tmux server is not the live one |
| `TMUX_GUARD_LIVE` | Socket of the tmux server the run was started in, if any |
| `GIT_CONFIG_GLOBAL`, `GIT_AUTHOR_*`, `GIT_COMMITTER_*` | A test identity |
| `VERBOSE`, `DEBUG` | `1` with `-v` or `-d`, otherwise `0` |

`$XDG_CONFIG_HOME/nvim` holds links to the files in `src/neovim` and a copy of
`lazy-lock.json`, because lazy.nvim rewrites the lock file when it installs
something. The installed Neovim plugins, Mason packages, treesitter parsers and
zinit plugins are linked into `XDG_DATA_HOME`, which means that tests need no
network and that anything new is installed into the private directory only.

Variables that lead to running programs (`TMUX`, `NVIM`, `KITTY_LISTEN_ON`) or to
the real home (`ZDOTDIR`, `RIPGREP_CONFIG_PATH`) are unset. Tmux servers that a
test leaves behind are stopped.

None of this applies to a test file that is started directly with `zsh`, except
for the tmux guard, which `lib/test_helpers.zsh` puts into `PATH` as well.

### Tests and tmux

You may be inside a tmux server while the tests run, and `tmux kill-server` in
the wrong place ends every session in it. A private `TMUX_TMPDIR` does not
prevent that: when the directory it names is gone, tmux uses `/tmp` instead,
where the live server is, and says nothing. `lib/guard/tmux` therefore stands in
front of the real tmux. It works out which server a command would reach, refuses
the live one, and names the socket for the rest.

The guard is the last line of defense. In a test:

- Name the socket in every tmux command: `-S` with a path in a directory of the
  test's own, or `-L` with a unique name. `-S` is best for anything that stops a
  server.
- Code under test that calls plain `tmux` gets a `TMUX_TMPDIR` that exists, and
  its server is stopped with `tmux -S "$TMUX_TMPDIR/tmux-$UID/default" kill-server`.
- Do not remove a socket directory while a process that uses it may still run.
- Do not call tmux by its full path, and do not put its directory before the
  guard in `PATH`. A directory with a stub named `tmux` may come first.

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

Skips: a file that cannot run at all calls `skip_file "reason"` (exit 77); it is
counted as skipped, not passed. Single checks skipped with `skip "reason"` inside
a file that runs are counted and listed at the end of the summary.

A file that defines `test_*` functions must call them, either itself or through
`run_test_functions`. `unit/framework/helpers_test.zsh` checks this.

Gotcha: `assert_x || assert_y` chains count a failure for every missed
alternative (each assert calls `fail()` internally before `||` moves on).
Put the alternative that actually matches first, or use a plain `if grep`
with an explicit `pass`/`fail`/`skip`.

Safety: test files that execute `install.sh`, `symlinks.sh`, `uninstall.sh`,
or `switch-theme.sh` MUST still sandbox `HOME` (and `XDG_CONFIG_HOME` where
read) into `$TEST_TMP_DIR` first, because a test file can be started without the
runner. `symlinks.sh` deletes and recreates `~/.config/nvim` on real runs.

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
