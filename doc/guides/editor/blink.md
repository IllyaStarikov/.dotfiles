# Completion with blink.cmp

> **The completion menu in insert mode: its keys, its sources, and why it sometimes stays closed**

The configuration is in
[`src/neovim/plugins/completion.lua`](../../../src/neovim/plugins/completion.lua). The
[blink.cmp documentation](https://cmp.saghen.dev/) describes every option.

## Keys

| Key               | In insert mode                                                    |
| ----------------- | ----------------------------------------------------------------- |
| `<Tab>`           | Accept the selected entry, or go to the next field of the snippet |
| `<CR>`            | Accept the selected entry, or start a new line                    |
| `<C-y>`           | Accept the selected entry                                         |
| `<C-n>`, `<Down>` | Next entry                                                        |
| `<C-p>`, `<Up>`   | Previous entry                                                    |
| `<C-e>`           | Close the menu                                                    |
| `<C-Space>`       | Open the menu, then show or hide the documentation of the entry   |
| `<C-b>`, `<C-f>`  | Scroll the documentation                                          |
| `<S-Tab>`         | Previous field of the snippet                                     |
| `<C-k>`           | Previous choice in the snippet, or show and hide the signature    |

The first entry is selected as soon as the menu opens, so `<Tab>` and `<CR>` take it. In TeX and
YAML, `<CR>` takes a snippet only after you selected it with `<C-n>` or `<C-p>`. Documentation
opens by itself after 500 ms.

With no menu and no snippet field ahead, `<Tab>` accepts the AI ghost text if there is any, and
indents otherwise. `<C-k>` starts a digraph where no language server offers signatures.

`<C-l>`, `<C-h>` and `<C-j>` belong to LuaSnip; see [Snippets](snippets.md).

## Sources

| Source     | Offers                                                        |
| ---------- | ------------------------------------------------------------- |
| `lsp`      | What the language server suggests                             |
| `path`     | File names                                                    |
| `snippets` | Snippets, except inside comments and strings                  |
| `buffer`   | Words from the buffers in visible windows, at most 5          |
| `minuet`   | AI suggestions from Ollama, or from Claude after `<leader>mc` |

An entry's place in the menu depends on how well it matches and on the `score_offset` of its source.

`minuet` is left out in Markdown, in buffers with ghost text (Python, C++ and Lua) and in files
that usually hold secrets, such as `.env`. Work machines do not have it.

In Markdown the menu waits for 3 characters, so that it does not open on every word. `<C-Space>`
opens it earlier.

To add a source, put its name into `sources.default`, and into `sources.per_filetype.markdown` if
Markdown should have it too. Then describe it under `sources.providers`.

## When Something Is Missing

- **No menu at all:** `:BlinkCmp status` shows the health report, with the sources in use and
  whether the compiled matcher is there.
- **No entries from the language server:** `:checkhealth vim.lsp` lists the running servers and
  their buffers.
- **No snippet in a comment or a string:** That is intended, since many triggers are plain words.
  `<C-l>` still expands one.
- **No AI entries in Python, C++ or Lua:** Ghost text replaces them. `<leader>mt` turns it off for
  the buffer and brings them back.
- **No AI at all:** Minuet pauses while Ollama does not answer, and says so once.

---

<p align="center">
  <a href="../README.md">← Back to Guides</a>
</p>
