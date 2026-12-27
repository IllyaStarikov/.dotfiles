# Neovim Key Bindings

Every mapping that does not belong to a plugin spec or to one filetype. **[KEYMAPS.md](KEYMAPS.md)
is the key reference**; this file explains how the mappings are organized.

## Files

`../keymaps.lua` sets the leader (Space) and loads the modules in this order:

| File             | Holds                                                           |
| ---------------- | --------------------------------------------------------------- |
| `core.lua`       | Save, clipboard, wrapped lines, macros, `:W` and similar typos  |
| `navigation.lua` | Windows, buffers, scrolling, going to the file under the cursor |
| `editing.lua`    | Indenting and moving lines, pasting over a selection            |
| `lsp.lua`        | Diagnostics and references                                      |
| `plugins.lua`    | Leader keys by category, and the keys of LaTeX buffers          |
| `debug.lua`      | `F5`: run a Python file, or start or continue debugging         |

Mappings also live next to the feature they need:

- `keys` in a plugin spec in `../plugins.lua`: debugging, Trouble, buffers, the most
  used Telescope pickers, SnipRun and others
- `../lsp.lua`: buffers with a language server
- `../gitsigns.lua`: hunk keys, in files that git tracks
- `../plugins/markdown-*.lua` and `../autocmds.lua`: Markdown and prose

## Adding a mapping

- lazy.nvim sets the `keys` of a spec at startup and replaces a mapping made here for the same key
  and mode. Define a key in one place only; a test fails when a key is in both.
- A `keys` entry needs an action. With only a description, the key is deleted when the plugin
  loads, and a shorter mapping may then run.
- Use mode `x` for Visual mappings. `v` also covers Select mode, where typed text has to replace a
  snippet placeholder.
- Give it a `desc`: which-key and `:Telescope keymaps` show it. A test fails without one.
- Check that the key is free with `:verbose map <key>`, and that it is not the start of a longer
  one: Neovim then waits for `timeoutlen` (500 ms).
- Add a row to KEYMAPS.md. A test compares its leader keys and its Markdown table with the live
  mappings, both ways. The row of a leader key that only one system has says `(macOS)` or
  `(Linux)`; the test runs as both.

## Tests

| Test in `test/unit/nvim/`       | Checks                                                |
| ------------------------------- | ----------------------------------------------------- |
| `keymaps_behavior_test.zsh`     | What happens when the keys are typed                  |
| `keymaps_lazy_plugins_test.zsh` | Plugins not loaded or turned off, and keys set twice  |
| `keymaps_doc_test.zsh`          | The keys in these two documents against the live ones |
| `plugin_spec_behavior_test.zsh` | Keys from `../plugins.lua`, including the debug keys  |

Run one with `./test/runner.zsh unit/nvim/keymaps_doc_test.zsh`.
