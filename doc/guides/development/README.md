# Development Standards and Guidelines

> **Code style, formatting, and development practices**

## Overview

This section contains guides for maintaining consistent code quality and style across the dotfiles repository and your development projects.

## Available Guides

### Fixy — Universal Code Formatter

The `fixy` script (documented in [tools/README.md](../tools/README.md)) combines:

- File operations (trailing whitespace, tabs)
- Language-specific formatters
- Smart quote normalization, by default only in plain text files, and with `-q` in any file that you
  name

### [Indentation Guide](indentation_guide.md)

Industry standard compliance:

- Python and Rust: 4 spaces
- Other languages: 2 spaces
- Exceptions: Go (tabs), Makefiles (tabs)

### [Style Guide](style_guide.md)

What Neovim does for each language:

- Indentation and line length
- `:Format`
- pylint with the Google rules

## Quick Reference

### Python

```python
# 4 spaces, 100 char lines
def example_function(parameter_one: str, parameter_two: int) -> bool:
    """Docstring with industry-standard format."""
    return True
```

### JavaScript/TypeScript

```javascript
// 2 spaces, modern syntax
const exampleFunction = async (param) => {
  const result = await fetchData(param);
  return result;
};
```

### Shell

```bash
# 2 spaces, industry standard
main() {
  local arg="${1}"
  if [[ -z "${arg}" ]]; then
    echo "Error: Missing argument" >&2
    return 1
  fi
}
```

## Enforcement

1. **Editor** - `src/editorconfig` sets the indentation while you type
2. **Formatters** - `fixy`, or `:Format` in Neovim, when you run them
3. **CI** - [lint.yml](../../../.github/workflows/lint.yml) lints the code and checks its formatting

The pre-commit hook looks for secrets only.

## Resources

- Industry-standard style guides
- Local copy: `styleguide/` (git submodule)

---

<p align="center">
  <a href="../README.md">← Back to Guides</a>
</p>
