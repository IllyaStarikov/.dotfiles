# Indentation Guide

This dotfiles repository follows industry-standard style guides for all languages.

Official style guide resources are included as a git submodule in `styleguide/`.

## Indentation Standards

### Python: 4 Spaces

Per PEP 8 standard:

- **Indent**: 4 spaces per indentation level
- **Line Length**: 100 characters maximum
- **Continuation Lines**: Use 4 space hanging indent

### Most Other Languages: 2 Spaces

- **C/C++**: 2 spaces (industry standard)
- **JavaScript/TypeScript**: 2 spaces (industry standard)
- **Shell Scripts**: 2 spaces (industry standard)
- **HTML/CSS**: 2 spaces (industry standard)
- **Lua**: 2 spaces
- **Ruby**: 2 spaces
- **Swift**: 2 spaces
- **LaTeX**: 2 spaces

### Exceptions

- **Rust**: 4 spaces (rustfmt standard)
- **Go**: Uses tabs (gofmt standard)
- **Makefiles**: Require tabs

## Configuration Files

### `src/editorconfig`

Linked to `~/.editorconfig`. It gives these standards to every editor that supports EditorConfig, in
projects without a file of their own.

### `src/language/`

The configuration of the formatters and linters, such as `ruff.toml`, `stylua.toml` and
`.clang-format`. Its [README](../../../src/language/README.md) lists all of them.

### Neovim Configuration

- **Default**: 2 spaces (set in `core/indentation.lua`)
- **By language**: `autocmds.lua` sets the other widths, such as 4 spaces for Python

## Automatic Formatting

`fixy` applies these standards when you run it. It uses the first formatter in the list that is
installed:

- Python: `yapf`, `ruff`, `black` or `autopep8`, and then `isort`
- JavaScript/TypeScript: `prettier` or `eslint`
- Shell: `shfmt` or `beautysh`
- Lua: `stylua`

`config/fixy.json` has the lists for all languages.

```bash
fixy main.py       # Clean up and format a file
fixy -n main.py    # Show what it would do
```

## Available Style Guide Resources

`styleguide/` includes:

### Configuration Files

- **Python**: `pylintrc`, `google_python_style.vim`
- **C/C++**: `eclipse-cpp-google-style.xml`, `google-c-style.el`

### Style Documentation

- **Python**: `pyguide.md`
- **C++**: `cppguide.md`
- **JavaScript**: `jsguide.md`
- **TypeScript**: `tsguide.md`
- **Shell**: `shellguide.md`
- **HTML/CSS**: `htmlcssguide.md`
- **Go**: `go/` directory
- **Objective-C**: `objcguide.md`
- **Java**: `javaguide.md`
- **R**: `Rguide.md`
- **Rust**: `rustguide.md`
