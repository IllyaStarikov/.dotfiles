# Modern Neovim Plugins Guide

The Lua plugins that took over from older Vim plugins, and the keys that come with them.

| Old plugin     | Now            | For                                     |
| -------------- | -------------- | --------------------------------------- |
| vim-airline    | lualine.nvim   | Statusline                              |
| tagbar         | aerial.nvim    | Outline of the symbols in a file        |
| vim-commentary | Comment.nvim   | Commenting code                         |
| vim-surround   | mini.surround  | Quotes, brackets and tags around text   |
| vim-easy-align | mini.align     | Lining up text in columns               |
| targets.vim    | mini.ai        | More text objects                       |
| vim-gitgutter  | gitsigns.nvim  | Changed lines, and staging them by hunk |
| vim-grepper    | telescope.nvim | Searching the project                   |

Their settings are in `src/neovim/plugins.lua`, or in a file of their own next to it. The keys of
Telescope and Gitsigns are in [KEYMAPS.md](../../../src/neovim/keymaps/KEYMAPS.md).

## mini.nvim

A collection of independent modules. Four are in use: the three below, and mini.pairs, which closes
brackets and quotes as you type.

### mini.surround

| Key                | Action                                         |
| ------------------ | ---------------------------------------------- |
| `ys{motion}{char}` | Add a pair around the text of a motion         |
| `yss{char}`        | Add a pair around the line                     |
| `S{char}`          | Add a pair around the selection in Visual mode |
| `ds{char}`         | Delete the pair                                |
| `cs{old}{new}`     | Replace the pair                               |

| You type | Before      | After         |
| -------- | ----------- | ------------- |
| `ysiw"`  | `word`      | `"word"`      |
| `yss)`   | `two words` | `(two words)` |
| `viwS]`  | `word`      | `[word]`      |
| `ds'`    | `'word'`    | `word`        |
| `cs"'`   | `"word"`    | `'word'`      |

An opening bracket also puts spaces inside the pair. `t` is an HTML tag and `f` a function call:
Neovim asks for the name when you add one.

### mini.align

| Key  | Action                      |
| ---- | --------------------------- |
| `ga` | Align a motion or selection |
| `gA` | Align with a preview        |

After the motion, press the character to align at: `gaip=` lines up the equal signs of a paragraph.

### mini.ai

More text objects, for use after `i` (inside) or `a` (around). When the cursor is not on one, the
next one is taken.

| You type      | Before        | After          | Text object       |
| ------------- | ------------- | -------------- | ----------------- |
| `diq`         | `x = "word"`  | `x = ""`       | `q`: any quote    |
| `dib`         | `x = [1, 2]`  | `x = []`       | `b`: any bracket  |
| `cianew<Esc>` | `call(a, b)`  | `call(new, b)` | `a`: argument     |
| `dinq`        | `"one" "two"` | `"one" ""`     | `n`: the next one |

The objects for a function (`if`, `af`), a class (`ic`, `ac`) and a block, condition or loop (`io`,
`ao`) end in an error. They need Treesitter queries named `textobjects`, which no installed plugin
has.

## Aerial.nvim

The outline of the symbols in a file, from Treesitter or the language server.

| Key          | Action                                   |
| ------------ | ---------------------------------------- |
| `<leader>oa` | Open or close the outline (Aerial)       |
| `<leader>oA` | Open or close the navigator, in a window |

| In the outline   | Action                                           |
| ---------------- | ------------------------------------------------ |
| `<CR>`           | Jump to the symbol                               |
| `p`              | Scroll to the symbol and stay in the outline     |
| `<C-j>`, `<C-k>` | Go down or up one line and scroll to that symbol |
| `{`, `}`         | Jump to the previous or next symbol              |
| `o`              | Toggle the symbol open or closed                 |
| `O`              | Toggle it recursively, with everything inside    |
| `q`              | Close the outline                                |
| `?`              | Show the other keys                              |

The keys to jump between symbols without the outline are in the Code section of KEYMAPS.md.

## Comment.nvim

| Key          | Action                                         |
| ------------ | ---------------------------------------------- |
| `gcc`        | Toggle the comment on the current line         |
| `gbc`        | Toggle a block comment around the current line |
| `gc{motion}` | Toggle linewise comments, also in Visual mode  |
| `gb{motion}` | Toggle block comments, also in Visual mode     |
| `gco`, `gcO` | Insert a comment below or above                |
| `gcA`        | Insert a comment at the end of the line        |

| You type      | Before    | After            |
| ------------- | --------- | ---------------- |
| `gcc`         | `local x` | `-- local x`     |
| `gcAwhy<Esc>` | `local x` | `local x -- why` |

`gc3j` comments the current line and the three below it, and `gcip` the paragraph.
