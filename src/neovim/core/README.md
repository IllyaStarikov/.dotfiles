# Neovim Core Settings

The basic options of the config. They need no plugin, and they are all that a Neovim too old for
the plugins gets (see `../init.lua`).

## Files

| File              | Sets                                                               |
| ----------------- | ------------------------------------------------------------------ |
| `init.lua`        | Loads the modules below                                            |
| `options.lua`     | Clipboard, completion menu, spelling, separators, fewer messages   |
| `indentation.lua` | Two-space indents; `../autocmds.lua` adjusts them per filetype     |
| `performance.lua` | Limits for large files, providers and runtime plugins that are off |
| `backup.lua`      | No swap files, persistent undo                                     |
| `search.lua`      | Case handling, highlighting, matching brackets                     |
| `folding.lua`     | Treesitter folds, all open at first                                |

Line numbers, list characters and other display options are in `../ui.lua`.

`init.lua` loads them in the order of the table. A module that fails does not stop the others: it
is reported, and listed in `:lua =vim.g.dotfiles_load_errors`. Load one by hand with
`require("core.options")`.

## Decisions

- **`gdefault` stays off.** With it on, an explicit `/g` means "first match only", which breaks
  substitutions typed from habit and those in plugins.
- **Yanks go to the system clipboard** (`unnamedplus`). Over SSH they are sent to the local
  terminal with OSC 52. Paste does not use OSC 52: most terminals block reading the clipboard,
  and Neovim would wait for an answer.
- **`writebackup` stays on.** The copy exists only while a file is being written. Without swap
  files, it is all that survives a write that fails halfway.
- **Secret files get no undo file.** Undo history on disk would keep a key readable after it was
  replaced. `backup.lua` lists the names: `.env*`, `*.pem`, `*.key`, `~/.ssh` and similar. A
  buffer that gets such a name later, from `:saveas` or its first `:write`, is included; one that
  only writes a copy under such a name, with `:write other.pem`, is not. Undo within a session
  still works.
- **Markdown folds by heading.** `markdown_folding` makes the runtime's filetype plugin replace the
  treesitter fold expression in Markdown buffers.
- **The personal dictionary is in the private repo**, or in `stdpath("data")` when that repo is
  missing. `options.lua` recompiles it when the word list is newer than the compiled file, because
  Neovim reads only the compiled one.

## Checking a setting

```vim
:verbose set scrolloff?   " the value, and the file that set it last
:checkhealth dotfiles     " whether every module loads
```

Tests: `test/unit/nvim/core_startup_test.zsh` and `test/unit/nvim/core_options_test.zsh`.

## Related Documentation

- [Neovim config](../README.md)
- [Option reference](https://neovim.io/doc/user/options.html)
