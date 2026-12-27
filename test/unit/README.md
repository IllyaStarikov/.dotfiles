# /test/unit - Unit Test Suite

## 1. What's in this directory and how to use it

This directory contains isolated unit tests that validate individual components of the dotfiles repository. Each subdirectory tests a specific component in isolation, ensuring basic functionality without dependencies on other systems.

### Files

| Directory | What its tests cover |
| --- | --- |
| `config` | Files that programs read: terminals, tmux, zsh, themes, formatters, CI workflows |
| `framework` | The test suite itself: the runner, the helpers, and the README files below `test/` |
| `lib` | The zsh library in `src/lib` |
| `nvim` | The Neovim configuration: options, mappings, commands, plugin specs, snippets |
| `scripts` | The commands in `src/scripts`, and the git configuration and hook |
| `setup` | `install.sh`, `update.sh`, `symlinks.sh` and `uninstall.sh` |

### How to run unit tests:

```bash
# Run all unit tests
./test/runner.zsh --unit

# Run the tests of one directory
./test/runner.zsh unit/nvim
./test/runner.zsh unit/setup

# Run a single file, with all of its output
./test/runner.zsh unit/nvim/init_zsh_test.zsh -v

# Run in CI mode
CI=true ./test/runner.zsh --unit
```

### Expected output:

```
▶ Testing: Neovim configuration
  ✓ init.lua exists and is valid
  ✓ Neovim starts without errors
  ✓ Required Neovim version
Results: 3 passed, 0 failed, 0 skipped
```

## 2. Why this directory exists

### Purpose:

Unit tests provide the first line of defense against configuration errors. They catch basic problems before they can cascade into system-wide failures.

### Why unit tests specifically:

1. **Fast feedback** - Unit tests run in < 5 seconds total
2. **Isolation** - Test one thing at a time without side effects
3. **Early detection** - Catch syntax errors and missing files immediately
4. **CI-friendly** - Can run in minimal environments without full setup
5. **Regression prevention** - Ensure fixes stay fixed

### Why organized by component:

- **Clarity** - Easy to find tests for specific functionality
- **Parallelization** - Different components can be tested simultaneously
- **Ownership** - Clear responsibility for test maintenance
- **Scalability** - New components get their own test directory

### Why we test these specific things:

- **Configuration syntax** - Invalid syntax breaks everything
- **File existence** - Missing files cause cascading failures
- **Version requirements** - Old versions lack required features
- **Permissions** - Wrong permissions prevent execution
- **Dependencies** - Missing dependencies cause runtime failures

## 3. Comprehensive overview

### Test Framework:

All tests use the shared test helper library (`../lib/test_helpers.zsh`):

```zsh
# Test structure
test_case "Description of what we're testing"
if [[ condition ]]; then
    pass
else
    fail "Reason for failure"
fi

# Assertions available
assert_file_exists "/path/to/file"
assert_command_exists "git"
assert_equals "$actual" "$expected"
assert_contains "$output" "substring"
```

### Performance Requirements:

- Individual test: < 100ms
- Component suite: < 1 second
- Full unit tests: < 5 seconds
- Memory usage: < 50MB

## 4. LLM Guidance

### For AI Assistants:

When working with unit tests, understand:

1. **Test independence** - Each test must work in isolation
2. **No side effects** - Tests shouldn't modify system state
3. **Fast execution** - Avoid network calls or slow operations
4. **Clear failures** - Error messages must be actionable
5. **Deterministic** - Same input always produces same output

### Writing new tests:

```bash
# Template for new unit test
#!/usr/bin/env zsh
set -euo pipefail

# Source test helpers
source "$TEST_DIR/lib/test_helpers.zsh"

# Describe the test suite
describe "Component Name"

# Setup (if needed)
setup_test

# Test cases
test_case "Feature works correctly"
if [[ -f "$DOTFILES_DIR/path/to/file" ]]; then
    pass
else
    fail "File not found at expected location"
fi

# Cleanup (if needed)
cleanup_test
```

### Test patterns to follow:

1. **Arrange-Act-Assert** - Setup, execute, verify
2. **One assertion per test** - Clear what failed
3. **Descriptive names** - Test name explains what's tested
4. **Guard clauses** - Skip tests that can't run
5. **Cleanup always** - Even after failures

### Common pitfalls to avoid:

- Don't test external dependencies (internet, servers)
- Don't rely on user-specific paths
- Don't assume tool versions
- Don't modify production configs
- Don't leave temp files

## 5. Lessons Learned

### What NOT to do:

#### ❌ Don't test with production configs

```bash
# BAD - Modifies real config
echo "test" >> ~/.zshrc

# GOOD - Use temp file
temp_rc=$(mktemp)
echo "test" >> "$temp_rc"
```

#### ❌ Don't assume environment

```bash
# BAD - Assumes brew is installed
brew list | grep -q package

# GOOD - Check first
if command -v brew >/dev/null; then
    brew list | grep -q package
else
    skip "Homebrew not installed"
fi
```

#### ❌ Don't use absolute timeouts

```bash
# BAD - Might be too short on slow systems
timeout 1 nvim --headless -c ':q'

# GOOD - Use generous timeout
timeout 10 nvim --headless -c ':q'
```

### Known Issues:

#### Issue: Tests pass locally but fail in CI

**Symptom**: Green locally, red in GitHub Actions
**Cause**: Different environment (macOS vs Linux)
**Fix**: Add platform detection

```bash
if [[ "$OSTYPE" == "darwin"* ]]; then
    # macOS-specific test
else
    skip "Test only runs on macOS"
fi
```

#### Issue: Neovim tests hang

**Symptom**: Test never completes
**Cause**: Plugin trying to download/install
**Fix**: Use --headless and timeout

```bash
timeout 5 nvim --headless -c ':qa' 2>&1
```

#### Issue: Permission denied errors

**Symptom**: Scripts fail with permission errors
**Cause**: Files not marked executable in git
**Fix**: Check and fix in setup

```bash
chmod +x "$DOTFILES_DIR/src/scripts/"*.sh
```

### Failed Approaches:

1. **Testing plugin functionality** - Too slow, moved to functional tests
   - Tried loading all plugins in unit tests
   - Took 30+ seconds just for plugin downloads
   - Now only test plugin specifications exist

2. **Network-dependent tests** - Unreliable in CI
   - Tried testing GitHub API integrations
   - Failed when rate limited or offline
   - Now mock network responses

3. **Interactive command testing** - Can't automate
   - Attempted testing fzf, telescope interactions
   - Required human input
   - Now only test they load without error

4. **Full installation testing** - Too destructive
   - Tried testing actual installation
   - Modified system state
   - Moved to integration tests with containers

### Best practices discovered:

1. **Always set pipefail**

   ```bash
   set -euo pipefail  # Fail on any error in pipeline
   ```

2. **Guard against missing variables**

   ```bash
   : ${DOTFILES_DIR:?"DOTFILES_DIR must be set"}
   ```

3. **Use process substitution for temp files**

   ```bash
   diff <(sort file1) <(sort file2)  # No temp files needed
   ```

4. **Check commands exist before use**

   ```bash
   command -v rg >/dev/null || skip "ripgrep not installed"
   ```

5. **Cleanup in trap for reliability**
   ```bash
   trap 'rm -f "$tmp_file"' EXIT
   ```

### Performance optimizations:

1. **Parallel test execution** - Run independent tests simultaneously
2. **Skip expensive tests in CI** - Use `CI` environment variable
3. **Cache test results** - Don't re-test unchanged files
4. **Lazy load test helpers** - Only source what's needed
5. **Early exit on failure** - Don't continue after critical failure

### Testing philosophy evolution:

1. **Started with monolithic tests** - One big test file
2. **Moved to component tests** - Separate files per component
3. **Added test helpers** - Shared assertion library
4. **Implemented categories** - Unit/functional/integration
5. **Added performance tests** - Regression prevention

## Troubleshooting

### Common Problems:

1. **Test not found**

   The runner finds every `.zsh` file below `test/unit`. Name it by its path below `test/`, or by
   part of that path.

2. **Helper functions not available**

   ```bash
   # Ensure TEST_DIR is set
   export TEST_DIR="$DOTFILES_DIR/test"
   # Source helpers
   source "$TEST_DIR/lib/test_helpers.zsh"
   ```

3. **Tests skipped unexpectedly**
   ```bash
   # Check prerequisites
   command -v required_command
   # Check environment
   echo $OSTYPE
   ```

### Debug techniques:

```bash
# Enable trace mode
set -x

# Add debug output
echo "DEBUG: variable = $variable" >&2

# Check exit codes
command || echo "Failed with code: $?"

# Time operations
time {
    expensive_operation
}
```

## Related Documentation

- [Test Helpers](../lib/README.md) - Assertion library
- [Functional Tests](../functional/README.md) - Feature testing
- [Integration Tests](../integration/README.md) - End-to-end testing
- [Test Suite](../README.md) - How the runner works, and the rules for tests
- [CI Configuration](../../.github/workflows/test.yml) - Automated testing
