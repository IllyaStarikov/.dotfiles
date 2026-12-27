# Unit Tests

One part of the repository at a time: a program reads its configuration file, a script runs on
prepared input, a library function gets arguments. Tests that use the configuration the way you
do are in [`../functional`](../functional/README.md), tests of several parts together in
[`../integration`](../integration/README.md).

## Running

```bash
./test/runner.zsh --unit                            # All of them
./test/runner.zsh unit/nvim                         # One directory
./test/runner.zsh unit/setup/symlinks_test.zsh -v   # One file, with all of its output
```

Use the runner rather than `zsh <file>`: it gives every file a home directory of its own.
[`../README.md`](../README.md) lists the other options, and says when a file counts as failed or
skipped.

## Files

| Directory | What its tests cover |
| --- | --- |
| `config` | Files that programs read (terminals, tmux, zsh, themes, CI), and the pages in `doc` |
| `framework` | The test suite itself: the runner, the helpers, and the README files below `test/` |
| `lib` | The zsh library in `src/lib` |
| `nvim` | The Neovim configuration: options, mappings, commands, plugin specs, snippets |
| `scripts` | The commands in `src/scripts`, and the git configuration and hook |
| `setup` | `install.sh`, `update.sh`, `symlinks.sh` and `uninstall.sh` |

The comment at the top of a file says what it tests. The runner starts every `.zsh` file in these
directories and nothing else: tests in another language need one that starts them, as
`scripts/wifi_debug_test.zsh` does for `scripts/wifi_debug_checks.py`.

## Writing One

[`../README.md`](../README.md) describes what a test can rely on and the rules for `HOME` and
tmux, and has a template. [`../lib/README.md`](../lib/README.md) lists the assertions and the
sandboxes. In this directory:

- Run the code and look at the result. A search for text in a script passes when the script is
  broken. For a configuration file, ask the program that reads it.
- Set `HOME` to a place below `TEST_TMP_DIR` before the test runs a script that writes there. For
  the scripts in `src/setup`, `lib/install_sandbox.zsh` does this, and replaces Homebrew, sudo and
  everything else that reaches the machine.
- Call `sandbox_theme` before a test switches the theme, and add the file to one of the lists in
  `config/theme_isolation_test.zsh`, which fails until it is there.
- Replace commands that use the network or the desktop with small scripts that record how they
  were called.
- Skip only when something that the test needs is missing, and say what.
- Break the code on purpose once, to see that the test fails.
- Add a new directory to the table. `framework/suite_test.zsh` compares it with what is there.
