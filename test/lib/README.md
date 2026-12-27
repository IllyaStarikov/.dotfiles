# Test Framework Library

Shared test framework and helpers for all test suites.

## Files

- `framework.zsh` - `test_helpers.zsh` plus `log` and default paths, for older tests
- `test_helpers.zsh` - Main test framework (assertions, helpers, Neovim test utilities)
- `guard/tmux` - Stands in front of the real tmux and refuses the live server

## Usage

```bash
# Source in test file
source "$TEST_DIR/lib/test_helpers.zsh"

# Write test
test_case "Feature should work"
if [[ condition ]]; then
    pass
else
    fail "Expected X but got Y"
fi
```

## Core Functions

### Test Organization

```bash
describe "Suite Name"    # Group tests
test_case "Test Name"    # Individual test
it "should do X"        # BDD style
```

### Assertions

```bash
assert_file_exists "/path"
assert_command_exists "git"
assert_equals "$actual" "$expected"
assert_contains "$text" "substring"
```

Every assertion takes an optional message as its last argument. A failure prints
the message, the compared values and the line that failed. Numeric assertions
fail when an operand is not an integer, and `assert_contains` fails when the text
to look for is empty.

### Test Results

```bash
pass                    # Mark success
fail "reason"          # Mark failure
skip "reason"          # Skip test
skip_file "reason"     # Skip the whole file and stop
```

### Running Test Functions

```bash
test_something() { assert_equals "$(my_command)" "expected"; }

run_test_functions     # Run every test_* function in this file, one result each
run_tests              # Print totals; status 1 on a failure or if nothing ran
```

### Helpers

```bash
setup_test             # Prepare environment
cleanup_test           # Clean up
sandbox_theme          # Call before running `theme` or switch-theme.sh
```

To replace a command, write a small executable into a directory in
`$TEST_TMP_DIR` and put that directory first in `PATH`. A shell function does not
work, because the scripts under test run in a process of their own.

### The tmux Guard

Where tmux is installed, sourcing `test_helpers.zsh` or `framework.zsh` puts
`guard/` first in `PATH`, and the runner does the same for every test file. From
then on `tmux` is a wrapper that

- refuses a command that would reach the live server: the default one in `/tmp`,
  or the one the tests were started in (`TMUX_GUARD_LIVE`, set from `$TMUX`);
- refuses plain `tmux` when neither `TMUX` nor `TMUX_TMPDIR` names a server, or
  when the directory in `TMUX_TMPDIR` is gone;
- passes everything else on, with the socket named by `-S`.

A refusal prints `tmux (test guard): refused` with the reason and exits with 1.
It means that the test has to name a socket of its own; see "Tests and tmux" in
[`../README.md`](../README.md) for the rules. `unit/framework/tmux_guard_test.zsh`
tests the guard with a recorder in place of tmux.

## Features

- Colored output with emoji indicators
- Test counters and summary
- Temporary file management
- Performance benchmarking

## Why Zsh

- Better arrays and error handling
- Native floating point math
- Extended globbing patterns
- More reliable than Bash for complex tests
