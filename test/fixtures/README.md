# Test Fixtures

Files that tests open when they need a whole source file, with the mistakes that make a language
server say something. Input of a few lines is easier to follow inside the test that uses it.

## Files

- `sample.lua` - A Lua module. Unfinished lines are syntax errors, so `luac -p` and stylua reject
  the file; `unknown_global` is undefined
- `sample.py` - A Python program with a documented class. It has no syntax errors, but
  `undefined_variable`, `pd` and `undefined_function` are undefined

[`../functional/lsp_completion_test.zsh`](../functional/lsp_completion_test.zsh) uses both. It
looks for some of the names in them, so run it after a change:

```bash
./test/runner.zsh functional/lsp_completion_test.zsh
```

## Using One

- Copy it below `TEST_TMP_DIR` and open the copy. Editors, formatters and language servers write
  to a file or next to it.
- Do not correct the mistakes. The linters in CI leave these files out, and `ignore` in
  [`config/fixy.json`](../../config/fixy.json) keeps `fixy` from formatting them unless you name
  one. `:Format` in Neovim names the file that is open.
- Add a new file to the list and use it in a test. `unit/framework/suite_test.zsh` checks both.
