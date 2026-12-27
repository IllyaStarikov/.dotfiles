# Language Configurations

Formatters, linters, and build tools for consistent code quality.

## Files

| File                 | Language | Tool         | Purpose                            |
| -------------------- | -------- | ------------ | ---------------------------------- |
| `.clang-format`      | C/C++    | clang-format | Google style, 100 cols             |
| `clangd_config.yaml` | C/C++    | clangd       | Inlay hints                        |
| `pyproject.toml`     | Python   | Multiple     | Black and isort, 100 cols          |
| `isort.cfg`          | Python   | isort        | Black-compatible imports, 100 cols |
| `ruff.toml`          | Python   | Ruff         | Fast linting and formatting        |
| `stylua.toml`        | Lua      | StyLua       | 2 spaces, 100 cols                 |
| `latexmkrc`          | LaTeX    | latexmk      | PDF compilation with bibliography  |
| `markdownlint.json`  | Markdown | markdownlint | Opt-in structural rules            |

## Usage

Files are symlinked to home directory during setup:

```bash
~/.clang-format
~/.config/clangd/config.yaml
~/.markdownlint.json
~/.ruff.toml
~/.isort.cfg
~/.config/black     # pyproject.toml; Black ignores one above the repository root
~/.latexmkrc
# etc...
```

On macOS clangd reads `~/Library/Preferences/clangd/config.yaml`, not `~/.config/clangd`.

### LaTeX shell escape

`latexmkrc` leaves shell escape at TeX's restricted default, because with `--shell-escape`
any document can run commands as you. Packages that need it have two ways to opt in:

- one build: `latexmk -shell-escape paper.tex`
- one project: a `.latexmkrc` next to the document with

  ```perl
  $lualatex = 'lualatex --interaction=nonstopmode --shell-escape --synctex=1 %O %S';
  ```

## Integration

### With Neovim

- `:Format` runs fixy on the current file; nothing is formatted on save
- clangd reads its user config (see the macOS path above); clang-tidy is turned off in `lsp.lua`

### With fixy script

```bash
fixy file.py   # yapf, then ruff, then black: the first one installed runs, then isort
fixy file.cpp  # clang-format, with the nearest .clang-format above the file
```

fixy passes its own options from `config/fixy.json` (100 columns for Python), so the Python
configs here matter when you run ruff, black or isort by hand, and in CI.

### From the command line

ruff and StyLua look for a config in the file's directory and its parents. `~/.ruff.toml` covers
everything under the home directory; StyLua has no such link, so name the config:

```bash
stylua --check --config-path src/language/stylua.toml src/neovim
ruff check --config src/language/ruff.toml src/cortex   # needed outside the home directory
```

## Key Settings

**Python**: 100 char lines (modern preference); pycodestyle, pyflakes and import-order rules;
Python 3.9 syntax in `src/cortex`, each project's own version elsewhere
**C/C++**: Google style base, 100 col limit; the language standard comes from the project
**Lua**: 2-space indent, expanded tables, 100 char limit
**Markdown**: ATX-style headers, valid links and references, no line length rule
**LaTeX**: LuaLaTeX, biber, and glossaries through `makeglossaries`

## Customization

Override locally by creating same files in project root.
Project configs take precedence over global ones.
