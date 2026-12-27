# Dotfiles Test Suite

A focused, signal-driven test suite for validating dotfiles functionality.

## Quick Start

```bash
# Run the unit and functional tests
./test/runner.zsh

# Run the unit tests only
./test/runner.zsh --quick

# Run everything
./test/runner.zsh --all

# Show the output of every test, and what the runner does
./test/runner.zsh --debug

# Run in CI mode: plain output
CI=1 ./test/runner.zsh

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

### Levels and Categories

| Option | Categories |
| --- | --- |
| `--quick` | unit |
| none, or `--standard` | unit, functional |
| `--full`, or `--ci` for the same in CI mode | also integration, performance, workflows |
| `--all` | also smoke, e2e, security, stress |

`--unit`, `--functional` and so on select single categories and can be combined. The
runner prints how many files each category has. `workflows` selects the unit tests of the
GitHub workflows, which run once even when both categories are selected.
`./test/runner.zsh --help` lists all options and environment variables.

## How the Runner Works

**Jobs.** Test files run one after the other. `-j N` runs up to N of them at the
same time, `--parallel` one per processor core. The output of a test is then
printed when it ends, in the same order as with one job. Performance and stress
tests always run alone. With `-v` and one job, a terminal shows the output while a
test runs.

**Time limits.** A test file is stopped after 120 seconds. The limit is for files that hang,
and leaves room for a busy machine, which can make a file three times slower. The few that
need more are listed in `time_limit` in `runner.zsh`. `TEST_TIMEOUT` sets one limit for all.
The summary names the files that took more than half of their limit, so that one that gets
slower is seen before it is stopped.

**Output.** Colors and the progress bar appear only on a terminal, and not with
`--no-color`, `NO_COLOR=1` or in CI mode. `--junit` also writes the results to
`test/test-results.xml`.

**Failures.** For a failed test the runner prints every failed check with the
name of its test case, the last 20 lines of output, the path of the full output
and the command to run the test again. It keeps the directory of that run,
`dotfiles_test.*`, with the files of each failed test and the plugins that its home
links to. Delete it when you no longer need it. Without a failure nothing is left.
`TEST_TMP_DIR` chooses where the runner creates its directory (default `/tmp`);
nothing else in there is touched.

**Interrupting.** Ctrl-C stops the running tests, prints the results so far and
exits with 130.

**Network.** `functional/optional_plugin_test.zsh` clones every Neovim plugin from
GitHub at the commit that `lazy-lock.json` pins, and nothing else: no plugin is
built or loaded. It goes through the proxy in `http_proxy` and `https_proxy`, if there is one.
No option runs it, not even `--all`. Ask for it with a variable:

```bash
NETWORK_TESTS=1 ./test/runner.zsh functional/optional_plugin_test.zsh
```

**Neovim plugins.** Tests that need them skip when they are not installed. With
`REQUIRE_NVIM_PLUGINS=1` they fail instead. The CI jobs that install the plugins set it,
so that they cannot pass without testing anything.

### What a Test Can Rely On

Every test file starts in an empty directory, its `TEST_TMP_DIR`. A relative name never leads
to the checkout, neither to read a file, which needs `$DOTFILES_DIR/`, nor to write one by
mistake. It also gets a home of its own, so that it cannot reach the real one whatever it runs:

| Variable | Value |
| --- | --- |
| `TEST_TMP_DIR` | An empty directory where the test starts, removed when it passes |
| `HOME` | An almost empty private home, outside `TEST_TMP_DIR` |
| `XDG_{CONFIG,CACHE,STATE,DATA}_HOME` | The usual directories in that home |
| `REAL_HOME` | The real home. Only for checks of the live machine; read only |
| `DOTFILES_DIR`, `TEST_DIR` | The checkout under test and its `test/` |
| `ZINIT_HOME` | The private view of the installed zinit, if there is one |
| `PYENV_ROOT` | The real pyenv, if there is one |
| `PATH` | Starts with `lib/guard`, whose `tmux` refuses the live server |
| `TMUX_TMPDIR` | Private, so the default tmux server is not the live one |
| `TMUX_GUARD_LIVE` | Socket of the tmux server the run was started in, if any |
| `TEST_TIMEOUT` | The time limit of the test file in seconds |
| `TEST_STAND_IN` | The program behind every `stand_in`, one copy for all tests of a run |
| `GIT_CONFIG_GLOBAL`, `GIT_AUTHOR_*`, `GIT_COMMITTER_*` | A test identity |
| `VERBOSE`, `DEBUG` | `1` with `-v` or `-d`, otherwise `0` |
| `USER`, `LOGNAME`, `SHELL`, `TMPDIR`, `LANG` | As in your shell |
| `LC_CTYPE` | As in your shell, or its `LC_ALL` if that is set; `LC_ALL` itself is not set |
| `LC_COLLATE` | `C`: `sort`, `comm` and `(o)` order by bytes on every system |
| `CI`, `CI_MODE`, `GITHUB_ACTIONS`, `REQUIRE_NVIM_PLUGINS`, `NETWORK_TESTS` | As in your shell |

`$XDG_CONFIG_HOME/nvim` holds links to the files in `src/neovim` and a copy of
`lazy-lock.json`, because lazy.nvim rewrites the lock file when it installs
something. The installed Neovim plugins, Mason packages, treesitter parsers and
zinit plugins are linked into `XDG_DATA_HOME`, which means that tests need no
network and that nothing new is added to the installed ones. These links are made
once for each run: a plugin that one test installs or removes is there or gone for
the tests that follow. Everything else in the home is private to one test file.

Nothing else from the shell where you start the runner reaches a test: no running program
(`TMUX`, `KITTY_LISTEN_ON`), no access token, no setting (`FZF_DEFAULT_OPTS`, `NO_COLOR`), and
no `TERM`. A test would otherwise pass here and fail in CI, where these are not set. One that
needs such a variable sets it.

A test has no terminal either, also when you start the runner in one: it cannot open
`/dev/tty`. With `-v` and one job it does write to yours. One that needs a terminal makes one
with `zpty`, as `run_on_terminal` in `unit/framework/runner_test.zsh` does.

Read such a terminal while its program runs. macOS throws away what the program wrote about
half a second after it has ended, and Linux does not, so a late read fails only on a busy Mac.
A test that reads later keeps a shell on the terminal until it has read the last line, as
`start_on_terminal` in `unit/config/theme_isolation_test.zsh` does.

When a test file ends, the runner stops what it has left running, tmux servers included. A
warning names the programs that were still in its process group. The test should stop these
itself, because nothing else does when it is started without the runner.

A test file that is started directly with `zsh` gets only a part of this, from
`lib/test_helpers.zsh`: `DOTFILES_DIR` and `TEST_DIR`, the tmux guard, `LC_CTYPE` and
`LC_COLLATE` as above, and a `TEST_TMP_DIR` where it starts and which is removed at the end.
**It runs with the real home**, the installed plugins, your terminal and all other variables of
your shell, so give it a private `HOME` if it can change anything there.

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

- **Times** - Compares how long Neovim, Zsh, the theme switch and the tmux status line take
  with the limits in [`performance/README.md`](performance/README.md)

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
├── e2e/                # End-to-end tests; e2e/runner.zsh runs those in Docker
├── fixtures/           # Sample files for the language server tests
├── functional/         # Tests of Neovim, git, tmux and zsh as they are used
├── integration/        # Tests of several components together
├── lib/                # Test framework and helpers, see lib/README.md
├── performance/        # Performance regression tests
├── smoke/              # Quick validation tests (smoke + regression)
├── stress/             # Edge case and extreme condition tests
├── unit/               # Tests of single configuration files and scripts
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
`exit 0` or an EXIT trap of its own cannot hide the failure. A file that is started
directly with `zsh` also ends with 1 then. Inside `run_test_functions`, a `test_*`
function returning non-zero is counted as a failure even if it never calls `fail()`.

Skips: a file that cannot run at all calls `skip_file "reason"` (exit 77); it is
counted as skipped, not passed. Single checks skipped with `skip "reason"` inside
a file that runs are counted and listed at the end of the summary.

A file that defines `test_*` functions must call them, either itself or through
`run_test_functions`. `unit/framework/helpers_test.zsh` checks this.

Gotcha: assertions joined with `||` count a failure for every missed alternative,
because each of them calls `fail()` before `||` moves on. To accept one of several
texts, use `assert_match "$output" "this|that"`.

Safety: test files that execute `install.sh`, `symlinks.sh`, `uninstall.sh`,
or `switch-theme.sh` MUST still sandbox `HOME` (and `XDG_CONFIG_HOME` where
read) into `$TEST_TMP_DIR` first, because a test file can be started without the
runner. On real runs `symlinks.sh` moves whatever is in the way of a link into
`~/.dotfiles.backups`. Start setup scripts with `zsh -f`: another zsh started after
the links were made reads the linked `~/.zshenv`.

Before running `theme` or `switch-theme.sh`, call `sandbox_theme` (in
`lib/test_helpers.zsh`). Sandboxing `HOME` is not enough for these: they also
reload the running tmux server and every kitty, and recolor the terminal the tests run in.
`unit/config/theme_isolation_test.zsh` runs the test files that do this and checks that
nothing leaks. It fails for a file that calls `sandbox_theme` and is in neither of its two
lists: `SUITES`, or `NOT_RUN` with a reason.

## Adding New Tests

Create `<category>/<name>_test.zsh`, for example `unit/scripts/my_script_test.zsh`:

```bash
#!/usr/bin/env zsh
# Test: my-script

source "${0:A:h:h:h}/lib/test_helpers.zsh"

describe "my-script"

test_prints_its_input() {
  local output
  output="$("$DOTFILES_DIR/src/scripts/my-script" hello)"
  assert_success $?
  assert_equals "$output" "hello"
}

run_test_functions
```

Run it with `./test/runner.zsh unit/scripts/my_script_test.zsh`. The runner finds every
`.zsh` file in a category directory; the executable bit does not matter. Fewer directory
levels need fewer `:h`. Use `$0` only before that line, which changes the directory.
[`lib/README.md`](lib/README.md) lists the assertions and helpers.

## Design Principles

1. **Signal over Coverage** - Test what matters, not everything
2. **Fast Feedback** - All tests should complete quickly
3. **Clear Failures** - Error messages should be actionable
4. **Few Dependencies** - The suite needs zsh, git, `timeout` from coreutils, and `setsid`
   (part of Linux) or perl (part of macOS) to take your terminal away from the tests. A test
   that needs another tool, such as nvim, tmux or python3, skips when it is missing
5. **Reproducible** - Tests should be deterministic

## Test Coverage

The suite includes:

- **Unit tests** for each script and configuration
- **Functional tests** for plugin functionality
- **Integration tests** for multi-component workflows
- **Performance tests** with a limit for each time that is measured
- **Security scanning** with Gitleaks integration
