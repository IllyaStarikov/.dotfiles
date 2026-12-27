# Snacks.nvim Guide

> **The file explorer, terminals, scratch buffers, start screen and other small tools in Neovim**

[Snacks.nvim](https://github.com/folke/snacks.nvim) is a collection of modules that can be used one
by one. Which ones are on, and how, is in `src/neovim/plugins/snacks.lua`. Searching for files and
text is not among them: that is Telescope, under `<leader>f`.

This page has the keys of Snacks only. All keys are in
[KEYMAPS.md](../../../src/neovim/keymaps/KEYMAPS.md).

## Start Screen

It appears when Neovim starts without a file.

| On the dashboard | Action                                       |
| ---------------- | -------------------------------------------- |
| `n`              | New file                                     |
| `x`              | Scratch buffer                               |
| `s`              | Restore the session of the current directory |
| `l`              | Lazy, the plugin manager                     |

The digit or letter next to a recent file or project opens it. `<leader>nD` brings the screen back
later.

## File Explorer

| Key          | Action                                        |
| ------------ | --------------------------------------------- |
| `<leader>oe` | Open the explorer, or close it                |
| `-`          | Open the explorer, or close it                |
| `<leader>oE` | Explorer in the directory of the current file |
| `<leader>of` | Explorer in a float                           |

`nvim <directory>` opens it too. The cursor starts in the list, where letters are commands:

| In the explorer | Action                                                    |
| --------------- | --------------------------------------------------------- |
| `i`             | Focus the input line, to filter the whole tree by name    |
| `/`             | Toggle the focus between the list and the input line      |
| `<CR>`, `l`     | Open the file or directory                                |
| `<C-s>`         | Open the file in a split                                  |
| `<C-v>`         | Open the file in a vsplit                                 |
| `h`             | Close the directory                                       |
| `Z`             | Close all directories                                     |
| `<BS>`          | Go up to the parent directory                             |
| `.`             | Focus on the directory, which becomes the top of the tree |
| `a`             | Add a file, or a directory when the name ends in `/`      |
| `r`             | Rename                                                    |
| `d`             | Delete (to the trash, if the system has one)              |
| `c`             | Copy                                                      |
| `m`             | Move the selected files here                              |
| `y`             | Yank the full path                                        |
| `p`             | Paste: copies the files whose paths were yanked here      |
| `o`             | Open with the application that the system uses for it     |
| `<C-t>`         | Open a terminal in the directory                          |
| `H`             | Toggle hidden files                                       |
| `I`             | Toggle files that git ignores                             |
| `P`             | Toggle the preview                                        |
| `]g`            | Next file with changes in git                             |
| `[g`            | Previous file with changes in git                         |
| `<Tab>`         | Select a file and go to the next                          |
| `?`             | Toggle the help, with the other keys                      |

With files selected, `d`, `c`, `m` and `y` act on all of them.

## Terminals

| Key           | Action                        |
| ------------- | ----------------------------- |
| `<leader>ot`  | Terminal                      |
| `<leader>os`  | Terminal in a split below     |
| `<leader>ov`  | Terminal in a vsplit          |
| `<leader>oT`  | Terminal in a float           |
| `<leader>otp` | Python in a floating terminal |
| `<leader>otn` | Node in a floating terminal   |

The same key hides the terminal and brings it back, with the shell still running. Each key has a
terminal of its own for each directory, and a count gives another one: `2<leader>ot`. `<Esc><Esc>`
leaves terminal mode, and then `q` hides the window and `gf` opens the file under the cursor.

## Scratch Buffers

| Key          | Action                                                 |
| ------------ | ------------------------------------------------------ |
| `<leader>xS` | Toggle the scratch buffer for the current type of file |
| `<leader>xn` | New scratch buffer: pick the type, the most used first |
| `<leader>xs` | Select one of the existing scratch buffers             |
| `<leader>xL` | List them, which is the same                           |

There is one per type of file, shared by all directories, and one more for each count:
`2<leader>xS`. They are saved in `~/.local/share/nvim/scratch`. `<CR>` runs the buffer, or the
selected lines, in Lua, Python, JavaScript, TypeScript, shell, Go and Rust.

## Git

| Key          | Action                                                  |
| ------------ | ------------------------------------------------------- |
| `<leader>gg` | Lazygit                                                 |
| `<leader>gG` | Lazygit for the repository in the directory of the file |
| `<leader>gl` | Blame the line: the last commits that changed it        |
| `<leader>gB` | Browse the file on GitHub or a similar site             |

In Lazygit, `?` lists the keys of the current panel.

## Buffers, Zen Mode and Toggles

| Key          | Action                                                |
| ------------ | ----------------------------------------------------- |
| `<leader>bd` | Delete the buffer and keep the window                 |
| `<leader>bD` | Delete all buffers                                    |
| `<leader>bO` | Delete the other buffers                              |
| `<leader>ez` | Zen mode: 100 columns, no git signs or diagnostics    |
| `<leader>eZ` | Zen zoom: the window alone, at full width             |
| `<leader>ew` | Toggle line wrapping (wrap)                           |
| `<leader>es` | Toggle spell checking                                 |
| `<leader>en` | Toggle line numbers                                   |
| `<leader>er` | Toggle relative line numbers                          |
| `<leader>eh` | Toggle the highlight of search results                |
| `<leader>ed` | Toggle diagnostics                                    |
| `<leader>ec` | Toggle conceal                                        |
| `<leader>nh` | Notification history                                  |
| `<leader>nd` | Dismiss the notifications                             |
| `ii`, `ai`   | The inner or full scope, by indentation (text object) |
| `[i`, `]i`   | Jump to the top or bottom edge of the scope           |

A toggle says in a notification what it did. Notifications go away after 5 seconds.

## Without a Key

- **Big files:** above 1.5 MB, or with lines of more than 1000 characters on average, a file opens
  without Treesitter, language servers and completion.
- **References:** the word under the cursor is highlighted wherever the language server finds it.
- **Images:** kitty and WezTerm show image files, and the images in Markdown.
- **Prompts and choices** of other plugins use the input line and the picker of Snacks.

## Changing Something

The options of each module are in its help page, such as `:help snacks-picker`. This puts the
explorer on the right:

```lua
picker = {
  enabled = true,
  sources = { explorer = { layout = { layout = { position = "right" } } } },
},
```

`:checkhealth snacks` shows what is on, and which programs are missing.

---

<p align="center">
  <a href="../README.md">← Back to Guides</a>
</p>
