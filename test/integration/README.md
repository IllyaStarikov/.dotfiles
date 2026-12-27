# Integration Tests

Several parts of the repository at work together: setup scripts on a new home directory, a
theme switch across all programs, key bindings from several files.

## Running

```bash
./test/runner.zsh --integration                             # All of them
./test/runner.zsh integration/setup                         # Those whose name starts with setup
./test/runner.zsh integration/theme_switching_test.zsh -v   # One file, with all of its output
```

## Files

- `dotfiles_sync_test.zsh` - The dotfiles pull in `update.sh`, run on temporary git repositories
- `keybinding_conflicts.zsh` - No key is bound twice within Neovim (per mode, plugin specs
  included), tmux (per key table) or zsh (per keymap)
- `scripts_functionality.zsh` - The scripts in `src/scripts` are executable, have no syntax
  errors and print their help
- `setup_scripts_test.zsh` - Every script in `src/setup` can be started, a dry run of
  `symlinks.sh` changes nothing, and git finds its settings through the links
- `setup_workflow_test.zsh` - Whole runs of `install.sh` for a new machine, and what a second run
  changes
- `theme_cleanup_test.zsh` - A theme test that is stopped halfway leaves no tmux server and no
  files behind
- `theme_picker_test.zsh` - The theme picker in a private tmux server
- `theme_switching_test.zsh` - What a switch writes for each program, and that a running tmux
  server follows

## Writing One

[`../README.md`](../README.md) describes what a test can rely on, and has a template. The code
under test here changes home directories and running programs, so in particular:

- Set `HOME` and the XDG directories to a place below `TEST_TMP_DIR` before the test runs a
  setup script, although the runner does so too: the file may be started without it.
  `lib/install_sandbox.zsh` also replaces Homebrew, sudo and everything else that reaches the
  machine.
- Call `sandbox_theme` before a test switches the theme, and use `lib/tmux_sandbox.zsh` for a
  tmux server.
- Add the file to the list. `unit/framework/suite_test.zsh` compares it with the directory.
