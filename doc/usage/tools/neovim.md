# Neovim Reference

> **Modern text editor configuration and usage**

This page has the commands and keys for a normal day. All keys are in
[KEYMAPS.md](../../../src/neovim/keymaps/KEYMAPS.md), and the
[README of the configuration](../../../src/neovim/README.md) explains how it is built.

## Quick Start

```bash
vi                 # The start screen
vi file.py         # Open a file
vi .               # Open the file explorer

vi -R file.py      # Read-only
vi +10 file.py     # Go to line 10
vi +/TODO file.py  # Go to the first match
```

`vi` is an alias for `nvim`; `vim` is Vim itself.

**Leader** = `Space`. Press it and wait, and a menu shows the keys that can follow.

## Modes

| Mode    | Key   | Purpose                 |
| ------- | ----- | ----------------------- |
| Normal  | `ESC` | Navigation and commands |
| Insert  | `i`   | Text input              |
| Visual  | `v`   | Text selection          |
| Command | `:`   | Ex commands             |
| Replace | `R`   | Replace text            |

## Essential Commands

### File Operations

| Command      | Action                       |
| ------------ | ---------------------------- |
| `:w`         | Save file (also with `C-s`)  |
| `:q`         | Quit                         |
| `:wq`        | Save and quit                |
| `:q!`        | Quit without saving          |
| `:e file`    | Open file                    |
| `:w newname` | Write a copy to another file |
| `:wa`        | Save all buffers             |
| `:qa`        | Quit all                     |

### Navigation

| Key       | Action                                      |
| --------- | ------------------------------------------- |
| `h/j/k/l` | Left/Down/Up/Right                          |
| `w/b`     | Next/Previous word                          |
| `0/$`     | Start/End of the line, as wrapped on screen |
| `gg/G`    | Top/Bottom of file                          |
| `{/}`     | Previous/Next paragraph                     |
| `%`       | Matching bracket                            |
| `*/#`     | Search the word under the cursor down/up    |

### Editing

| Key     | Action                       |
| ------- | ---------------------------- |
| `i/a`   | Insert before/after cursor   |
| `I/A`   | Insert at start/end of line  |
| `o/O`   | New line below/above         |
| `x/X`   | Delete char forward/backward |
| `dd`    | Delete line                  |
| `yy`    | Copy line                    |
| `p/P`   | Paste after/before           |
| `u/C-r` | Undo/Redo                    |

## Plugins

### Package Manager (lazy.nvim)

```vim
:Lazy             # Open lazy UI
:Lazy sync        # Install, clean and update plugins
:Lazy log         # Show recent updates
:Lazy restore     # Go back to the versions in lazy-lock.json
:Mason            # Language servers, linters and formatters
```

`update` in the shell updates all of them.

### Key Plugins

| Plugin        | Purpose                     | Key Command  |
| ------------- | --------------------------- | ------------ |
| Telescope     | Fuzzy finder                | `<leader>ff` |
| Treesitter    | Syntax highlighting         | Auto         |
| LSP           | Language support            | `gd`, `K`    |
| Blink.cmp     | Completion                  | `Tab`        |
| Snacks.nvim   | Explorer, terminal, LazyGit | `<leader>oe` |
| CodeCompanion | AI assistance               | `<leader>ac` |

## File Navigation

### Telescope

```vim
<leader>ff    # Find files
<leader>fg    # Live grep
<leader>fb    # Browse buffers
<leader>fh    # Help tags
<leader>fr    # Recent files
<leader>f/    # Grep the word under the cursor
```

### File Explorer

`<leader>oe` opens the explorer. In it:

| Key  | Action                                           |
| ---- | ------------------------------------------------ |
| `CR` | Open file, or open and close directory           |
| `BS` | Go up to the parent directory                    |
| `a`  | Add a file, or a directory with a `/` at the end |
| `d`  | Delete                                           |
| `r`  | Rename                                           |
| `?`  | Toggle the list of all keys                      |

## Code Intelligence

### LSP Features

| Key          | Action                   |
| ------------ | ------------------------ |
| `gd`         | Go to definition         |
| `gr`         | Find references          |
| `gi`         | Go to implementation     |
| `<leader>ct` | Go to type definition    |
| `K`          | Show hover docs          |
| `<leader>ca` | Code actions             |
| `<leader>rn` | Rename symbol            |
| `[d/]d`      | Previous/Next diagnostic |

### Completion

| Key   | Action                        |
| ----- | ----------------------------- |
| `Tab` | Accept completion             |
| `C-n` | Select the next item          |
| `C-p` | Select the previous item      |
| `C-e` | Hide the menu                 |
| `C-f` | Scroll the documentation down |
| `C-b` | Scroll the documentation up   |

## AI Integration

### CodeCompanion

```vim
<leader>ac    # Open chat
<leader>aa    # Show actions menu
<leader>ai    # Inline assistance

" With selection
<leader>ao    # Optimize code
<leader>af    # Fix bug
<leader>ae    # Explain code
<leader>ar    # Review code
```

## Git Integration

### Fugitive

```vim
:Git          # Git status
:Git add %    # Stage current file
:Git commit   # Commit
:Git push     # Push changes
:Gdiffsplit   # View diff
:Git blame    # View blame
```

### Gitsigns

| Key          | Action                       |
| ------------ | ---------------------------- |
| `]c`         | Next hunk                    |
| `[c`         | Previous hunk                |
| `<leader>hs` | Stage hunk                   |
| `<leader>hr` | Reset hunk                   |
| `<leader>hp` | Preview hunk                 |
| `<leader>hb` | Blame line                   |
| `<leader>hB` | Toggle blame at the line end |

## Window Management

### Splits

| Key         | Action           |
| ----------- | ---------------- |
| `C-w s`     | Horizontal split |
| `C-w v`     | Vertical split   |
| `C-w c`     | Close window     |
| `C-w o`     | Close others     |
| `C-h/j/k/l` | Navigate windows |
| `C-w =`     | Equal size       |
| `C-w _`     | Max height       |
| `C-w \|`    | Max width        |

### Tabs

| Command      | Action                                      |
| ------------ | ------------------------------------------- |
| `:tabnew`    | New tab                                     |
| `:tabclose`  | Close tab                                   |
| `<leader>wl` | Next tab                                    |
| `<leader>wh` | Previous tab                                |
| `gt`         | Open the file under the cursor in a new tab |

## Advanced Features

### Macros

```vim
qa           # Record macro to register 'a'
q            # Stop recording
@a           # Play macro 'a'
@@           # Repeat last macro
100@a        # Play macro 100 times
```

### Marks

```vim
ma           # Set mark 'a'
`a           # Jump to mark 'a'
'a           # Jump to line of mark 'a'
:marks       # List all marks
```

### Registers

Copied and deleted text goes to the system clipboard, and `p` pastes from it.

```vim
"ay          # Yank to register 'a'
"ap          # Paste from register 'a'
"0p          # Paste the last yank, also after a delete
:reg         # View all registers
```

### Search and Replace

```vim
/pattern     # Search forward
?pattern     # Search backward
n/N          # Next/Previous match
:s/old/new/  # Replace in line
:%s/old/new/g # Replace in file
:%s/old/new/gc # Replace with confirm
```

## Customization

In `~/.dotfiles/src/neovim/`:

| To change        | Edit                                                                    |
| ---------------- | ----------------------------------------------------------------------- |
| Options          | `core/options.lua`, `core/indentation.lua`, `core/search.lua`, `ui.lua` |
| Keys             | `keymaps/`, or the `keys` of a plugin in `plugins.lua`                  |
| Plugins          | `plugins.lua`, with the long configurations in `plugins/`               |
| Language servers | `lsp.lua`                                                               |
| Autocommands     | `autocmds.lua`                                                          |
| Commands         | `commands.lua`                                                          |
| Snippets         | `snippets/`                                                             |

Before you add a key, read
[Adding a mapping](../../../src/neovim/keymaps/README.md#adding-a-mapping). `:ReloadConfig` restarts
Neovim with the changes.

## Troubleshooting

### Health Check

```vim
:checkhealth dotfiles # This configuration: modules, tools, theme
:checkhealth vim.lsp  # Language servers
:checkhealth          # Everything
```

### Debug Mode

```bash
# Without this configuration and its plugins
nvim --clean

# With verbose logging
nvim -V9nvim.log

# Profile startup
nvim --startuptime startup.log
```

### Common Issues

| Issue                          | Solution                                                  |
| ------------------------------ | --------------------------------------------------------- |
| Slow startup                   | Check `:StartupTime` and `:Lazy profile`                  |
| Plugin errors after an update  | `:Lazy restore`                                           |
| LSP not working                | `:checkhealth vim.lsp`; `:Mason` lists what is installed  |
| Colors wrong                   | `:ReloadTheme`; `echo $COLORTERM` should say `truecolor`  |
| A part of the config not there | `:lua =vim.g.dotfiles_load_errors` says what did not load |

## Tips

1. Use **relative numbers** for quick jumps: `5j`, `10k`
2. Use **marks** for file positions: `ma`, `` `a ``
3. **Dot repeat**: `.` repeats last change
4. **Text objects**: `ci"` change inside quotes
5. **Multiple lines**: Visual block mode `C-v`, then `I` or `A`

---

<p align="center">
  <a href="README.md">← Back to Tools</a>
</p>
