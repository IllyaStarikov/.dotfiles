# Test Framework Library

Shared test framework and helpers for all test suites.

## Files

- `test_helpers.zsh` - Test cases, assertions and helpers. Every test file sources it
- `framework.zsh` - `test_helpers.zsh` plus `log`, for older tests
- `guard/tmux` - Stands in front of the real tmux and refuses the live server
- `stand_in.sh` - Runs the commands of every program that `stand_in` makes
- `check_shell_syntax.zsh` - Script that checks every shell script in the repository

These prepare a private environment for one kind of test. The comment at the top of
each file explains its functions.

- `install_sandbox.zsh` - Run the scripts of `src/setup` with fake commands only
  (`new_sandbox`, `fake`, `run_install`, `calls`)
- `zsh_sandbox.zsh` - Start shells with this checkout's `zshenv` and `zshrc`
  (`new_sandbox`, `sandbox_zsh`, `make_stub`)
- `tmux_sandbox.zsh` - Private tmux servers and a safe end for them
  (`new_tmux_sandbox`, `sandbox_tmux`, `stop_tmux_sandbox`)
- `nvim_sandbox.zsh` - Run the Neovim configuration without plugins, headless or on a
  terminal (`nvim_sandbox_init`, `nvim_sandbox_config`, `nvim_sandbox_driver`)
- `nvim_embed.zsh` - Type keys into a Neovim with some of the installed plugins
  (`nvim_embed_setup`, `nvim_embed_run`); `nvim_embed.lua` is its Lua side
- `nvim_full.zsh` - Type keys into the complete Neovim configuration
  (`nvim_full_setup`, `nvim_full_run`), or make a copy of the installed plugins that can
  be written to (`link_nvim_plugins`); `nvim_full.lua` is its Lua side
- `nvim_offline.lua` - Keep that configuration from downloading or installing anything
- `workflow_sandbox.zsh` - Run the steps of a GitHub workflow with fake commands
  (`new_runner`, `run_job`, `run_step`)

These do one thing for the tests of several files:

- `child_zsh.zsh` - Run code in a clean zsh and keep its output (`run_child`)
- `markdown.zsh` - Read sections, code blocks and tables of a Markdown page
  (`section`, `code_in`, `table_rows`, `commands_in`)
- `nvim_probe.zsh` - Run each case in a new `nvim --clean` that quits after it (`probe`)
- `press_tab.zsh` - Press Tab after a command line and read what zsh offers (`press_tab`)

## Usage

```bash
# Source in test file, here for one in unit/scripts/
source "${0:A:h:h:h}/lib/test_helpers.zsh"

# Write test
test_case "Feature should work"
if [[ condition ]]; then
    pass
else
    fail "Expected X but got Y"
fi
```

This sets `TEST_DIR`, `DOTFILES_DIR` and `TEST_TMP_DIR`, unless the runner has done so, and
changes to `TEST_TMP_DIR`. A `TEST_TMP_DIR` that it made is removed when the file ends, after
an EXIT trap of the file, also with Ctrl-C, SIGHUP or SIGTERM. A file that sets its own traps for
these signals has to call `exit` in them, for the first signal only: `timeout` sends two. Call
`exit_on_signals` for traps that do that. The directory stays when there is a tmux socket in it.

## Core Functions

### Test Organization

```bash
describe "Group"                     # Print a heading
test_case "Name"                     # Name the checks that follow
it "should do X"                     # The same
```

### Results

```bash
pass                                 # Count a passed check
fail "reason"                        # Count a failed check; returns 1
skip "reason"                        # Count a skipped check
skip_file "reason"                   # Skip the whole file: stop with status 77
```

A file with a failed check ends with a status other than 0, also when it is started
without the runner and when its last line is `exit 0`. Checks in a subshell are not
counted, because the counters are variables.

### Assertions

```bash
assert_equals "$actual" "$expected"
assert_not_equals "$actual" "$unwanted"
assert_contains "$text" "part"
assert_not_contains "$text" "part"
assert_match "$text" "this|that"     # Extended regular expression
assert_empty "$text"
assert_not_empty "$text"
assert_less_than "$number" 10
assert_greater_than "$number" 10
assert_success "$status"             # Without an argument: $?
assert_failure "$status"
assert_file_exists "/path"
assert_file_contains "/path" "text"  # Basic regular expression
assert_file_executable "/path"       # Also called assert_executable
assert_directory_exists "/path"
assert_symlink_exists "/path"
```

Every assertion takes an optional message as its last argument. A failure prints
the message, the compared values and the line of the test, also when a helper of
this directory made the check. Numeric assertions fail when an operand is not an
integer, and `assert_contains` fails when the text to look for is empty.

An assertion that holds prints and counts nothing: call `pass` after the last one, or
write a test function. Do not join assertions with `||`, since each one that does not
hold counts as a failure. `assert_match` accepts one of several texts.

### Running Test Functions

```bash
test_something() { assert_equals "$(my_command)" "expected"; }

run_test_functions                   # Run every test_* function, one result each
test_suite "Name" test_something     # Run only the named ones, under a heading
run_tests                            # Print totals; status 1 on a failure or if nothing ran
```

`run_test_functions` counts a function as passed when it returns 0 and recorded no
failure, as skipped when it calls `skip` or returns 77, and otherwise as failed.

### Helpers

```bash
setup_test                           # Empty TEST_TMP_DIR
cleanup_test                         # The same, at the end
exit_on_signals                      # Run the EXIT trap also after Ctrl-C, SIGHUP or SIGTERM
stand_in "$dir/git" <<<'echo "$*"'   # Make a program that runs these shell commands
system_tools_without "$dir" jq       # Fill $dir, a PATH with the system's tools but jq and tmux
snapshot_dir "$HOME"                 # Print what is in there, to compare it after a change
sandbox_theme                        # Call before running `theme` or switch-theme.sh
nvim_plugins_synced                  # True when the Neovim plugins are installed
missing_plugin telescope.nvim        # Skip the test: this plugin is not installed
```

A file that starts the whole Neovim configuration calls `skip_file` when
`nvim_plugins_synced` is false, because CI does not install the plugins in every job. In
a job that does, `REQUIRE_NVIM_PLUGINS=1` makes `nvim_plugins_synced` and
`nvim_embed_setup` fail the file when they are missing, and `missing_plugin` the test.

A helper that no test calls is dead code: `unit/framework/helpers_test.zsh` fails for it.
It also fails for a test file that defines a function of the same name.

### Replacing Commands

```bash
mkdir -p "$TEST_TMP_DIR/bin"
stand_in "$TEST_TMP_DIR/bin/git" <<EOF
echo "git \$*" >>"$TEST_TMP_DIR/calls"
[ "\$1" = status ] || exit 1
EOF
path=("$TEST_TMP_DIR/bin" $path)
```

The scripts under test run in a process of their own, where a shell function of the
test does not exist, so a command is replaced by a program that comes first in `PATH`.
`stand_in` writes its shell commands (bash) to `<path>.sh` and makes `<path>` a link to a
copy of `stand_in.sh`, which runs them. All stand-ins share that copy, so do not write to
`<path>` itself. Call `stand_in` again to change the commands, and remove `<path>` first to
put something else there.

A new script with `chmod +x` works too, but macOS checks every new executable file when
it is started for the first time. That takes a second or more on a busy machine. `stand_in`
starts its copy once before it returns, so that this does not happen while a test waits for a
stand-in.

### The tmux Guard

Where tmux is installed, sourcing `test_helpers.zsh` or `framework.zsh` puts
`guard/` first in `PATH`, and the runner does the same for every test file. From
then on `tmux` is a wrapper that

- refuses a command that would reach the live server: the default one in `/tmp`,
  or the one the tests were started in (`TMUX_GUARD_LIVE`, set from `$TMUX`);
- refuses plain `tmux` when neither `TMUX` nor `TMUX_TMPDIR` names a server, or
  when the directory in `TMUX_TMPDIR` is gone;
- refuses every server when `id` is not in `PATH`, because the live one is then unknown;
- passes everything else on, with the socket named by `-S`.

A refusal prints `tmux (test guard): refused` with the reason and exits with 1.
It means that the test has to name a socket of its own; see "Tests and tmux" in
[`../README.md`](../README.md) for the rules. `unit/framework/tmux_guard_test.zsh`
tests the guard with a recorder in place of tmux.

## Why Zsh

- Better arrays and error handling
- Native floating point math
- Extended globbing patterns
- More reliable than Bash for complex tests
