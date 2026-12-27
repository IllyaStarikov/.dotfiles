# Smoke Tests

Quick checks that the dotfiles work at all on this machine: the programs that they need are
installed, and Neovim, zsh, tmux and git accept their settings. The other directories test
what each part does in detail.

## Running

```bash
./test/runner.zsh --smoke                        # All of them
./test/runner.zsh smoke/quick_check.zsh -v       # One file, with all of its output
make lint                                        # Only code_quality_test.zsh
```

## Files

- `basic_functionality.zsh` - The commands that the dotfiles need are installed, the
  configuration files are readable, the scripts are executable, and nobody else can write to a
  file of the checkout
- `basic_operations_test.zsh` - Neovim edits a file, the most used aliases are defined, a script
  runs, and other users cannot write to `gitconfig`
- `code_quality_test.zsh` - Linters and formatters for Lua, Python and TOML, the syntax of shell
  scripts and JSON, shell scripts that shfmt cannot read, whitespace, and exit statuses that
  `local` hides
- `critical_functionality_test.zsh` - Neovim starts and `zshrc` loads without an error message, a
  private tmux server accepts `tmux.conf`, and the most important files exist
- `key_functionality_test.zsh` - Theme switch, formatter, git hook, aliases, completion, key
  bindings and language servers
- `quick_check.zsh` - git reads `gitconfig`, `PATH` is set after `zshrc`, and the links in the
  real home lead somewhere

## Writing One

[`../README.md`](../README.md) describes what a test can rely on, and has a template. A check
here is about this repository or this machine: one that no change to them can break is not
worth its time.

- An exit status of 0 is not enough. Neovim and zsh also end with 0 after an error in their
  configuration, so look at what they print. `critical_functionality_test.zsh` does this, and
  gives its own checks a broken configuration to find.
- A check that starts Neovim with this configuration is skipped when the plugins are not
  installed (`nvim_plugins_synced`). One CI job installs them, and there it fails instead.
- Add the file to the list above.
