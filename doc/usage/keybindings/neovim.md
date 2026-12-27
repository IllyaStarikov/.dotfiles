# Neovim Keybindings

> **Keybinding reference for Neovim**

## Leader Key: `Space`

Most custom commands start with the Space key. Keybindings are organized by prefix. The same tables
are next to the code, in [KEYMAPS.md](../../../src/neovim/keymaps/KEYMAPS.md), and
`<leader>fk` searches the live mappings.

## Leader Key Prefixes

| Prefix      | Category                     |
| ----------- | ---------------------------- |
| `<leader>a` | AI (CodeCompanion)           |
| `<leader>b` | Buffer                       |
| `<leader>c` | Code (symbols, LSP, run)     |
| `<leader>d` | Debug (DAP)                  |
| `<leader>e` | Editor (zen, toggles)        |
| `<leader>f` | Find (Telescope)             |
| `<leader>g` | Git                          |
| `<leader>h` | Hunks (Gitsigns)             |
| `<leader>l` | Language (filetype-specific) |
| `<leader>m` | Minuet (AI completion)       |
| `<leader>n` | Notes (notifications)        |
| `<leader>o` | Open (explorer, terminal)    |
| `<leader>q` | Quickfix                     |
| `<leader>r` | Rename                       |
| `<leader>s` | Search and snippets          |
| `<leader>t` | Trouble (diagnostics lists)  |
| `<leader>u` | Undotree                     |
| `<leader>w` | Window                       |
| `<leader>x` | Scratch                      |
| `<leader>y` | Yank to the clipboard        |

---

## AI (`<leader>a`)

Not mapped on a work machine, where CodeCompanion does not load.

| Keys         | Action                   |
| ------------ | ------------------------ |
| `<leader>ac` | Chat                     |
| `<leader>aa` | Actions palette          |
| `<leader>ai` | Inline assistance        |
| `<leader>ae` | Explain code (visual)    |
| `<leader>ar` | Review code (visual)     |
| `<leader>ao` | Optimize code (visual)   |
| `<leader>af` | Fix bug (visual)         |
| `<leader>at` | Generate tests (visual)  |
| `<leader>am` | Add comments (visual)    |
| `<leader>an` | New chat                 |
| `<leader>al` | Toggle chat              |
| `<leader>as` | Stop                     |
| `<leader>a1` | Small model              |
| `<leader>a2` | Medium model             |
| `<leader>a3` | Large model              |
| `<leader>a?` | List models              |
| `<leader>aM` | Use MLX (macOS)          |
| `<leader>aO` | Use Ollama (macOS)       |
| `<leader>aX` | Start MLX server (macOS) |

## Buffer (`<leader>b`)

| Keys           | Action                     |
| -------------- | -------------------------- |
| `<leader>bd`   | Delete buffer              |
| `<leader>bD`   | Delete all buffers         |
| `<leader>bo`   | Close other buffers        |
| `<leader>bO`   | Delete other buffers       |
| `<leader>br`   | Close buffers to the right |
| `<leader>bl`   | Close buffers to the left  |
| `<leader>bp`   | Pin or unpin buffer        |
| `<leader>bP`   | Close unpinned buffers     |
| `<leader>bb`   | List buffers               |
| `<leader>b1-9` | Buffer 1-9 in the tab line |

## Code (`<leader>c`)

| Keys         | Action                          |
| ------------ | ------------------------------- |
| `<leader>cl` | Run line (SnipRun)              |
| `<leader>cr` | Run file, or selection (visual) |
| `<leader>cR` | Reset runner                    |
| `<leader>cc` | Clear runner output             |
| `<leader>cf` | Format with fixy                |
| `<leader>cm` | Make (pick target)              |
| `<leader>cM` | Make (default)                  |
| `<leader>cn` | Next symbol                     |
| `<leader>cp` | Previous symbol                 |
| `<leader>cN` | Next symbol (parent)            |
| `<leader>cP` | Previous symbol (parent)        |
| `<leader>cg` | Go to symbol                    |
| `<leader>cF` | Find symbols (Telescope)        |
| `<leader>ca` | Code action                     |
| `<leader>ch` | Hover                           |
| `<leader>cd` | Go to definition                |
| `<leader>cD` | Go to declaration               |
| `<leader>ci` | Go to implementation            |
| `<leader>ct` | Go to type definition           |

The symbol keys take a count: `3<leader>cn` goes three symbols on, and `3<leader>cg` to the third
symbol of the file. The symbol outline is under Open (`<leader>oa` and `<leader>oA`), and rename is
`<leader>rn`.

## Debug (`<leader>d`)

| Keys          | Action                 |
| ------------- | ---------------------- |
| `<leader>db`  | Toggle breakpoint      |
| `<leader>dB`  | Conditional breakpoint |
| `<leader>dlp` | Log point              |
| `<leader>dc`  | Continue/Start         |
| `<leader>dr`  | Restart                |
| `<leader>dt`  | Terminate              |
| `<leader>dq`  | Close                  |
| `<leader>ds`  | Step over              |
| `<leader>di`  | Step into              |
| `<leader>do`  | Step out               |
| `<leader>dj`  | Down stack frame       |
| `<leader>dk`  | Up stack frame         |
| `<leader>dR`  | Open REPL              |
| `<leader>dE`  | Evaluate expression    |
| `<leader>dbc` | Clear breakpoints      |
| `<leader>dbl` | List breakpoints       |
| `<leader>drl` | Run last config        |
| `<leader>dro` | Run to cursor          |
| `<leader>du`  | Toggle UI              |
| `<leader>dU`  | Open UI                |
| `<leader>dC`  | Close UI               |
| `<leader>de`  | Evaluate under cursor  |
| `<leader>dS`  | Sidebar (scopes)       |
| `<leader>dF`  | Sidebar (frames)       |
| `<leader>dh`  | Hover variables        |
| `<leader>dp`  | Preview variables      |
| `<leader>dvt` | Toggle virtual text    |

## Editor (`<leader>e`)

| Keys         | Action                  |
| ------------ | ----------------------- |
| `<leader>ez` | Zen mode                |
| `<leader>eZ` | Zen zoom                |
| `<leader>ew` | Toggle wrap             |
| `<leader>es` | Toggle spell            |
| `<leader>en` | Toggle line numbers     |
| `<leader>er` | Toggle relative numbers |
| `<leader>eh` | Toggle search highlight |
| `<leader>ed` | Toggle diagnostics      |
| `<leader>ec` | Toggle conceal          |

## Find (`<leader>f`)

| Keys          | Action             |
| ------------- | ------------------ |
| `<leader>ff`  | Files              |
| `<leader>fF`  | Files (+hidden)    |
| `<leader>fr`  | Recent files       |
| `<leader>fd`  | Dotfiles/config    |
| `<leader>fp`  | Plugin files       |
| `<leader>fg`  | Grep / selection   |
| `<leader>fG`  | Grep (+hidden)     |
| `<leader>f/`  | Word under cursor  |
| `<leader>fb`  | Buffers            |
| `<leader>fm`  | Marks              |
| `<leader>fj`  | Jump list          |
| `<leader>f;`  | Resume last        |
| `<leader>f:`  | Command history    |
| `<leader>fh`  | Help               |
| `<leader>fc`  | Commands           |
| `<leader>fk`  | Keymaps            |
| `<leader>fs`  | Document symbols   |
| `<leader>fS`  | Workspace symbols  |
| `<leader>fie` | Insert emoji       |
| `<leader>fim` | Insert math symbol |
| `<leader>fig` | Insert gitmoji     |

## Git (`<leader>g`)

| Keys         | Action             |
| ------------ | ------------------ |
| `<leader>gg` | Lazygit            |
| `<leader>gG` | Lazygit (file dir) |
| `<leader>gb` | Blame file         |
| `<leader>gl` | Blame line         |
| `<leader>gB` | Browse in GitHub   |
| `<leader>gf` | Git files          |
| `<leader>gs` | Status             |
| `<leader>gS` | Status (Telescope) |
| `<leader>gc` | Commits            |
| `<leader>gC` | Buffer commits     |
| `<leader>gd` | Diff in a split    |
| `<leader>gD` | Diff (Gitsigns)    |

## Hunks (`<leader>h`)

In files that git tracks. `<leader>hs` and `<leader>hr` also take a Visual selection.

| Keys         | Action                              |
| ------------ | ----------------------------------- |
| `<leader>hs` | Stage hunk, or unstage a staged one |
| `<leader>hu` | Unstage hunk                        |
| `<leader>hr` | Reset hunk                          |
| `<leader>hS` | Stage buffer                        |
| `<leader>hR` | Reset buffer                        |
| `<leader>hp` | Preview hunk                        |
| `<leader>td` | Preview hunk inline                 |
| `<leader>hb` | Blame line                          |
| `<leader>hB` | Toggle blame at the line end        |
| `<leader>hd` | Diff against index                  |
| `<leader>hD` | Diff against the commit before HEAD |
| `]c` / `[c`  | Next/previous hunk                  |
| `ih`         | The hunk, as a text object          |

## Language (`<leader>l`)

### LaTeX (`<leader>ll`)

| Keys          | Action             |
| ------------- | ------------------ |
| `<leader>llc` | Compile            |
| `<leader>llv` | View PDF           |
| `<leader>lls` | Stop               |
| `<leader>llt` | TOC                |
| `<leader>llk` | Clean              |
| `<leader>llK` | Clean all          |
| `<leader>lli` | Info               |
| `<leader>llb` | Bold (visual)      |
| `<leader>lli` | Italic (visual)    |
| `<leader>ll$` | Math mode (visual) |

VimTeX adds its own keys, such as `]]` and `[[` for the next and previous section: see
`:help vimtex-default-mappings`. To jump from the PDF to the source, start in the PDF viewer.

### Markdown (`<leader>lm` and motions)

| Keys          | Action                                                      |
| ------------- | ----------------------------------------------------------- |
| `<leader>lmp` | Toggle rendering                                            |
| `<leader>lmP` | Toggle browser preview                                      |
| `<leader>lmx` | Toggle checkbox                                             |
| `<leader>lmt` | Insert TOC                                                  |
| `<leader>lml` | Add link                                                    |
| `<leader>lmn` | New list item below                                         |
| `<leader>lmN` | New list item above                                         |
| `]]`          | Next heading                                                |
| `[[`          | Previous heading                                            |
| `gs`          | Toggle a style over a motion: `gsiwb` makes a word bold     |
| `gs` (visual) | Toggle a style on the selection: `gsc` makes it code        |
| `gss`         | Toggle a style on the line: `gssi` makes it italic          |
| `gsd`         | Delete a style around the cursor: `gsdb` deletes bold       |
| `gsr`         | Change one style to another: `gsrbi` makes bold text italic |
| `gx`          | Follow the link under the cursor                            |
| `<C-s>` (i)   | Fix last typo, stay in insert                               |
| `<leader>z`   | Fix last typo                                               |

The style comes last: `b` bold, `i` italic, `c` code, `s` strikethrough. In Markdown, `gs` does not
open the file under the cursor.

## Minuet (`<leader>m`)

| Keys         | Action                  |
| ------------ | ----------------------- |
| `<leader>mo` | Use Ollama backend      |
| `<leader>mc` | Use Claude backend      |
| `<leader>mt` | Toggle virtual text     |
| `<leader>mb` | Toggle blink completion |

## Notes (`<leader>n`)

| Keys         | Action                |
| ------------ | --------------------- |
| `<leader>nh` | Notification history  |
| `<leader>nd` | Dismiss notifications |
| `<leader>nD` | Dashboard             |

## Open (`<leader>o`)

| Keys          | Action              |
| ------------- | ------------------- |
| `<leader>oe`  | Explorer            |
| `<leader>oE`  | Explorer (file dir) |
| `<leader>of`  | Explorer float      |
| `<leader>oa`  | Aerial outline      |
| `<leader>oA`  | Aerial navigator    |
| `<leader>ot`  | Terminal            |
| `<leader>oT`  | Terminal float      |
| `<leader>os`  | Terminal split      |
| `<leader>ov`  | Terminal vsplit     |
| `<leader>otp` | Python terminal     |
| `<leader>otn` | Node terminal       |

## Quickfix (`<leader>q`)

| Keys         | Action              |
| ------------ | ------------------- |
| `<leader>qo` | Open quickfix       |
| `<leader>qc` | Close quickfix      |
| `<leader>qn` | Next item           |
| `<leader>qp` | Previous item       |
| `<leader>ql` | Open location list  |
| `<leader>qL` | Close location list |
| `<leader>qf` | Find in quickfix    |

## Trouble (`<leader>t`)

| Keys         | Action             |
| ------------ | ------------------ |
| `<leader>tt` | Diagnostics        |
| `<leader>tb` | Buffer diagnostics |
| `<leader>tq` | Quickfix list      |
| `<leader>tl` | Location list      |
| `<leader>tr` | LSP references     |
| `<leader>ts` | Symbols            |
| `<leader>tT` | Todo comments      |

`gR` also opens LSP references in Trouble.

## Window (`<leader>w`)

| Keys          | Action              |
| ------------- | ------------------- |
| `<leader>w-`  | Split horizontal    |
| `<leader>w\|` | Split vertical      |
| `<leader>wd`  | Close window        |
| `<leader>wo`  | Close other windows |
| `<leader>w=`  | Equal size          |
| `<leader>wn`  | New tab             |
| `<leader>wc`  | Close tab           |
| `<leader>wO`  | Close other tabs    |
| `<leader>wl`  | Next tab            |
| `<leader>wh`  | Previous tab        |

## Scratch (`<leader>x`)

| Keys         | Action                                  |
| ------------ | --------------------------------------- |
| `<leader>xS` | Toggle scratch (current ft or markdown) |
| `<leader>xn` | New scratch (pick filetype)             |
| `<leader>xs` | Select scratch                          |
| `<leader>xL` | List scratches                          |

Scratch buffers persist in `~/.local/share/nvim/scratch/` and auto-save.
The filetype picker sorts by most-used filetypes.

---

## Non-Leader Keymaps

### Navigation

| Keys               | Action                     |
| ------------------ | -------------------------- |
| `Ctrl+h/j/k/l`     | Window navigation          |
| `Shift+Up/Down`    | Resize height              |
| `Shift+Left/Right` | Resize width               |
| `Tab` / `S-Tab`    | Next/prev buffer           |
| `S-h` / `S-l`      | Next/prev buffer           |
| `[b` / `]b`        | Next/prev buffer           |
| `[t` / `]t`        | Next/prev TODO comment     |
| `[q` / `]q`        | Next/prev quickfix         |
| `[l` / `]l`        | Next/prev location         |
| `[w` / `]w`        | Next/prev diagnostic       |
| `[d` / `]d`        | Next/prev diagnostic       |
| `[W` / `]W`        | Next/prev error            |

### File Navigation

| Keys | Action                       |
| ---- | ---------------------------- |
| `gf` | Go to file (line and column) |
| `gw` | Open file in new tab         |
| `gv` | Open file in vsplit          |
| `gs` | Open file in split           |
| `gt` | Open file in new tab         |
| `-`  | Open explorer                |

### LSP

| Keys     | Action           |
| -------- | ---------------- |
| `Ctrl+]` | Definition / tag |
| `Ctrl+\` | Find references  |
| `K`      | Hover            |
| `gd`     | Definition       |
| `gD`     | Declaration      |
| `gi`     | Implementation   |
| `gr`     | References       |
| `gl`     | Show diagnostics |
| `F2`     | Rename           |
| `F4`     | Code action      |

In buffers with a language server `gr` runs at once, so Neovim's own `grn`, `gra`, `grr`, `gri`,
`grt` and `grx` cannot be typed there in Normal mode. Use `F2`, `F4`, `gr`, `gi` and `<leader>ct`
for the first five; `grx` runs a code lens, as does `:lua vim.lsp.codelens.run()`.

`Ctrl+]` is Neovim's own key: it goes to the definition where a language server is attached, and
follows the tag or help link elsewhere.

### Editing

| Keys               | Action                                                      |
| ------------------ | ----------------------------------------------------------- |
| `<` / `>` (visual) | Indent and stay in visual                                   |
| `Alt+j/k`          | Move line down/up                                           |
| `J` / `K` (visual) | Move selection down/up                                      |
| `p` (visual)       | Paste without yanking                                       |
| `S` (visual)       | Surround the selection                                      |
| `Q`                | Play macro q                                                |
| `J`                | Join lines (cursor stays)                                   |
| `0` / `$`          | Start/end of the screen line when wrapped, else of the line |

### Clipboard

| Keys         | Action                   |
| ------------ | ------------------------ |
| `<leader>y`  | Yank to system clipboard |
| `<leader>Y`  | Yank line to clipboard   |
| `<leader>yp` | Yank the absolute path   |
| `<leader>p`  | Paste without yanking    |
| `<leader>D`  | Delete without yanking   |
| `<leader>d`  | The same, see below      |

`<leader>d` is also the prefix of the debug keys, so with the motion `iw` it steps into a call.
Use `<leader>D` for motions that start with a letter of the Debug table.

### Scroll Centering

| Keys       | Action                 |
| ---------- | ---------------------- |
| `Ctrl+d/u` | Scroll and center      |
| `n` / `N`  | Search and center      |
| `*` / `#`  | Word search and center |

### Completion (Insert Mode)

| Keys              | Action                                             |
| ----------------- | -------------------------------------------------- |
| `Tab`             | Accept the entry, or go to the next snippet field  |
| `Enter`           | Accept the entry, or start a new line              |
| `Ctrl+y`          | Accept the entry                                   |
| `S-Tab`           | Previous snippet field                             |
| `Ctrl+n` / `Down` | Next entry                                         |
| `Ctrl+p` / `Up`   | Previous entry                                     |
| `Ctrl+e`          | Close the menu                                     |
| `Ctrl+Space`      | Open the menu, then show or hide the documentation |
| `Ctrl+f`          | Scroll the documentation down                      |
| `Ctrl+b`          | Scroll the documentation up                        |
| `Ctrl+k`          | Previous snippet choice, or show the signature     |
| `Ctrl+j`          | Next choice in the snippet                         |
| `Ctrl+l`          | Expand a snippet, or go to the next snippet field  |
| `Ctrl+h`          | Previous snippet field                             |

[Completion with blink.cmp](../../guides/editor/blink.md) says where the entries come from, and
[Snippets](../../guides/editor/snippets.md) lists the snippets.

### Misc

| Keys                               | Action                         |
| ---------------------------------- | ------------------------------ |
| `Ctrl+s`                           | Save                           |
| `:W` `:Q` `:Wq` `:Wa` `:Qa` `:Wqa` | Same as in lower case          |
| `Ctrl+p`                           | Find files                     |
| `Ctrl+t`                           | Open the menu                  |
| `Ctrl+a`                           | Select all                     |
| `Esc`                              | Clear search highlight         |
| `<leader><leader>`                 | Select to end of line          |
| `<leader>sw`                       | Replace word under cursor      |
| `<leader>sl`                       | Browse snippets                |
| `<leader>st`                       | Search TODO comments           |
| `<leader>R`                        | Repeat the last async command  |
| `<leader>u`                        | Toggle Undotree                |
| `<leader>rn`                       | Rename symbol (LSP)            |
| `,cs`                              | Copy relative path             |
| `,cl`                              | Copy absolute path             |
| `F5`                               | Run Python file / DAP continue |
| `F10`                              | DAP step over                  |
| `F11`                              | DAP step into                  |
| `F12`                              | DAP step out                   |

`F5` saves and runs a Python file. In other files, and during a debug session, it starts or
continues debugging.

---

<p align="center">
  <a href="README.md">← Back to Keybindings</a>
</p>
