# config/

Settings that scripts and applications in this repository share. Shell scripts read the JSON files
with `get_config` and `load_config_array` from `src/lib/config.zsh`, which need `jq`.

| File                  | Purpose                                        | Read by                                                              |
| --------------------- | ---------------------------------------------- | -------------------------------------------------------------------- |
| `cortex/config.yaml`  | Providers and default model of Cortex          | `src/cortex/cortex/config.py`                                        |
| `fixy.json`           | Formatters for each file extension             | `src/scripts/fixy`                                                   |
| `macos-defaults.json` | macOS settings that a full install writes      | `install.sh`                                                         |
| `packages.json`       | Packages for each package manager              | `install.sh`, `update.sh`                                            |
| `standards.json`      | Font, line length and limits of all configs    | `src/scripts/validate-configs`                                       |
| `themes.json`         | Theme families, variants and defaults          | `src/theme/`, `symlinks.sh`, `src/neovim/ui.lua`, `theme` completion |
| `timeouts.json`       | Time limits, and versions of Python and pynvim | `install.sh`, `fetch-quotes`                                         |
| `urls.json`           | Installers with their checksums, and APIs      | `src/lib/installer.zsh`, `install.sh`, `fetch-quotes`                |

`install.sh`, `update.sh` and `symlinks.sh` are in `src/setup/`.

The applications do not read `standards.json`. It records the values that their own configs must
have, and `validate-configs` exits 1 if one of them differs. Change a value in both places.

Cortex only reads `cortex/config.yaml`. Its runtime files (selected model, logs, PID files,
`cortex.env`, download history) are in `${XDG_STATE_HOME:-~/.local/state}/cortex`.

## fixy.json

- `formatters`: the command and arguments of each formatter. `{file}` stands for the file to
  format, `{dotfiles}` for this repository, and `{tmpdir}` for a temporary directory that is removed
  when the file is done.
- `extensions`: the language of each file extension and its formatters. The first formatter in the
  list that is installed is used. Those under `additional` run after it.
- `ignore`: generated files, and test fixtures that are broken on purpose. They are formatted only
  when they are named on the command line. Each entry is a glob that matches the end of a path. The
  list applies in a repository that has a `config/fixy.json`, and with `fixy --config` in any other.

For example, this formats Python with yapf, or with the next formatter that is installed, and then
sorts the imports:

```json
{
  "extensions": {
    "py": {
      "language": "Python",
      "formatters": ["yapf", "ruff", "black", "autopep8"],
      "additional": ["isort"]
    }
  }
}
```

To add a formatter, define it under `formatters` and put its name in the list of each extension that
it is for. `fixy --verbose <file>` shows which formatter was used.

Some of what fixy does is not set here. For example, it replaces curly quotes by default only in
`txt` and `text` files. `fixy --help` has the options for that.
