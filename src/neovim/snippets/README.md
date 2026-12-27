# Snippets

[LuaSnip](https://github.com/L3MON4D3/LuaSnip) snippets, one Lua file per filetype. The file name
is the filetype: `python.lua` applies to Python buffers and `all.lua` to every buffer. Two files
serve related filetypes too: `sh.lua` also bash and zsh, and `javascript.lua` also JSX, TypeScript
and TSX. [`../plugins/snippets.lua`](../plugins/snippets.lua) sets that up with
`luasnip.filetype_extend`, loads the files, sets the keys, and decides which filetypes also use
friendly-snippets.

## Triggers

The most useful ones. For the full list, press `<leader>sl` or run `:LuaSnipListAvailable` in a
buffer of that filetype.

| File                  | Triggers                                                                 |
| --------------------- | ------------------------------------------------------------------------ |
| `all.lua`             | `todo`, `fixme`, `hack`, `todoa` (author), `todop` (priority)            |
| `c.lua`               | `main`, `guard`, `inc`, `struct`, `for`, `malloc`, `err`, `pr`           |
| `cpp.lua`             | `main`, `class`, `lambda`, `forr`, `uptr`, `guard`, `hfile`, `cppfile`   |
| `html.lua`            | `html5`, `link`, `script`, `form`, `input`, `table`, `img`               |
| `java.lua`            | `main`, `class`, `ctor`, `method`, `for`, `try`, `stream`, `test`        |
| `javascript.lua`      | `fn`, `af`, `async`, `class`, `prom`, `fetch`, `rfc`, `rfce`, `useState` |
| `markdown.lua`        | `h2`, `link`, `img`, `code`, `table`, `task`, `details`, `frontmatter`   |
| `python.lua`          | `main`, `def`, `class`, `method`, `dataclass`, `try`, `with`, `lc`, `dc` |
| `sh.lua`              | `shebang`, `fn`, `for`, `case`, `getopts`, `read`, `trap`, `exists`      |
| `tex.lua`             | `doc`, `sec`, `eq`, `align`, `fig`, `table`, `cite`, `ref`, `enumerate`  |
| `typescript.lua`      | `int` (interface), `type`                                                |
| `typescriptreact.lua` | `int`, `type`, read from typescript.lua                                  |

- The `all.lua` tags take the comment syntax from `commentstring` and add none inside an existing
  comment. Inside a comment, and in prose such as Markdown and TeX, they are left out of the
  completion menu, but `Ctrl+l` expands them. Plain text has no comment syntax, so they do nothing
  there.
- The TeX triggers work with or without the backslash: `eq` and `\eq` insert the same text.
- In Markdown the completion menu opens after three characters, so expand a shorter trigger such
  as `h2` with `Ctrl+l`.

## Keys

These work in insert mode and while a placeholder is selected.

| Key               | Action                                                               |
| ----------------- | -------------------------------------------------------------------- |
| `Tab`             | Accept the selected menu entry, else jump to the next placeholder    |
| `Enter`           | Accept the selected menu entry                                       |
| `Ctrl+l`          | Expand the trigger, or jump to the next placeholder                  |
| `Ctrl+h`, `S-Tab` | Jump to the previous placeholder                                     |
| `Ctrl+j`          | Next option of a choice (wraps around)                               |
| `Ctrl+k`          | Previous option of a choice; outside a choice, toggle signature help |

- `Tab` and `Enter` expand a snippet only from the open completion menu, whose first entry is
  selected already. With the menu closed, use `Ctrl+l`.
- Where Treesitter highlights the buffer, the menu leaves snippets out inside comments and strings.
- In TeX and YAML, `Enter` expands a snippet only after you moved to it with `Ctrl+n` or `Ctrl+p`,
  so that it ends the line as usual. `Tab` expands the first entry there too.
- The `Ctrl` keys act on a snippet only while the cursor is on one of its lines. On other lines
  `Ctrl+h` deletes a character, `Ctrl+j` starts a new line and `Ctrl+l` only expands a trigger.

`Tab`, `Enter` and `Ctrl+k` are set in [`../plugins/completion.lua`](../plugins/completion.lua).
`test/functional/nvim_completion_keys_test.zsh` presses the keys and checks what they do.

## Adding a snippet

Add an entry to the table that the filetype's file returns:

```lua
s("req", {
  t("local "),
  i(1, "module"),
  t(' = require("'),
  i(2),
  t('")'),
  i(0), -- final cursor position
}),
```

The text of `i()` must be a string. For a default computed at expansion time, such as a name taken
from the file, use a dynamic node as the `class` snippet in `python.lua` does.

In a choice, write an alternative that is only text as `t("2>&1")`, not as `{ t("2>&1") }`. A table
needs a placeholder: without one `Ctrl+j` cannot leave the alternative, or never gets to the choice.

LuaSnip reloads a snippet file when it is saved. `test/unit/nvim/snippet_expansion_test.zsh`
expands snippets and checks the text they insert, and checks the trigger table above.
