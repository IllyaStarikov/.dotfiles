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
| `<leader>l` | Language (filetype-specific) |
| `<leader>n` | Notes (notifications)        |
| `<leader>o` | Open (explorer, terminal)    |
| `<leader>q` | Quickfix                     |
| `<leader>w` | Window                       |
| `<leader>x` | Scratch                      |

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
| `<leader>bb`   | List buffers               |
| `<leader>b1-9` | Buffer 1-9 in the tab line |

## Code (`<leader>c`)

| Keys         | Action                          |
| ------------ | ------------------------------- |
| `<leader>cr` | Run file, or selection (visual) |
| `<leader>cm` | Make (pick target)              |
| `<leader>cM` | Make (default)                  |
| `<leader>cn` | Next symbol                     |
| `<leader>cp` | Previous symbol                 |
| `<leader>cN` | Next symbol (parent)            |
| `<leader>cP` | Previous symbol (parent)        |
| `<leader>cg` | Go to symbol                    |
| `<leader>cF` | Find symbols (Telescope)        |
| `<leader>ca` | Code action                     |
| `<leader>rn` | Rename symbol (LSP)             |
| `<leader>ch` | Hover                           |
| `<leader>cd` | Go to definition                |
| `<leader>cD` | Go to declaration               |
| `<leader>ci` | Go to implementation            |
| `<leader>ct` | Go to type definition           |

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
| `<leader>gc` | Commits            |
| `<leader>gC` | Buffer commits     |
| `<leader>gd` | Diff in a split    |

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

To jump from the PDF to the source, start in the PDF viewer.

### Markdown (`<leader>lm`)

| Keys          | Action                 |
| ------------- | ---------------------- |
| `<leader>lmp` | Toggle rendering       |
| `<leader>lmP` | Toggle browser preview |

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

---

## Non-Leader Keymaps

### Navigation

| Keys               | Action                 |
| ------------------ | ---------------------- |
| `Ctrl+h/j/k/l`     | Window navigation      |
| `Shift+Up/Down`    | Resize height          |
| `Shift+Left/Right` | Resize width           |
| `Tab` / `S-Tab`    | Next/prev buffer       |
| `S-h` / `S-l`      | Next/prev buffer       |
| `[b` / `]b`        | Next/prev buffer       |
| `[t` / `]t`        | Next/prev TODO comment |
| `[q` / `]q`        | Next/prev quickfix     |
| `[l` / `]l`        | Next/prev location     |
| `[w` / `]w`        | Next/prev diagnostic   |
| `[W` / `]W`        | Next/prev error        |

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
| `gd`     | Definition       |
| `gD`     | Declaration      |
| `gi`     | Implementation   |
| `gr`     | References       |
| `K`      | Hover            |
| `Ctrl+]` | Definition / tag |
| `Ctrl+\` | Find references  |

`Ctrl+]` is Neovim's own key: it goes to the definition where a language server is attached, and
follows the tag or help link elsewhere.

### Editing

| Keys               | Action                    |
| ------------------ | ------------------------- |
| `<` / `>` (visual) | Indent and stay in visual |
| `Alt+j/k`          | Move line down/up         |
| `J` / `K` (visual) | Move selection down/up    |
| `p` (visual)       | Paste without yanking     |
| `S` (visual)       | Surround the selection    |
| `Q`                | Play macro q              |
| `J`                | Join lines (cursor stays) |

### Clipboard

| Keys        | Action                   |
| ----------- | ------------------------ |
| `<leader>y` | Yank to system clipboard |
| `<leader>Y` | Yank line to clipboard   |
| `<leader>p` | Paste without yanking    |
| `<leader>D` | Delete without yanking   |
| `<leader>d` | The same, see below      |

`<leader>d` is also the prefix of the debug keys, so with the motion `iw` it steps into a call. Use
`<leader>D` for motions that start with a letter of the Debug table.

### Scroll Centering

| Keys       | Action                 |
| ---------- | ---------------------- |
| `Ctrl+d/u` | Scroll and center      |
| `n` / `N`  | Search and center      |
| `*` / `#`  | Word search and center |

### Completion (Insert Mode)

| Keys         | Action           |
| ------------ | ---------------- |
| `Tab`        | Accept/Next      |
| `S-Tab`      | Previous         |
| `Ctrl+n`     | Next item        |
| `Ctrl+p`     | Previous item    |
| `Ctrl+y`     | Confirm          |
| `Ctrl+e`     | Cancel           |
| `Ctrl+Space` | Trigger manually |
| `Ctrl+f`     | Scroll docs down |
| `Ctrl+b`     | Scroll docs up   |

### Misc

| Keys               | Action                         |
| ------------------ | ------------------------------ |
| `Ctrl+s`           | Save                           |
| `Ctrl+a`           | Select all                     |
| `Esc`              | Clear search highlight         |
| `<leader><leader>` | Select to end of line          |
| `<leader>sw`       | Replace word under cursor      |
| `,cs`              | Copy relative path             |
| `,cl`              | Copy absolute path             |
| `F5`               | Run Python file / DAP continue |
| `F10`              | DAP step over                  |
| `F11`              | DAP step into                  |
| `F12`              | DAP step out                   |

`F5` saves and runs a Python file. In other files, and during a debug session, it starts or
continues debugging.

---

<p align="center">
  <a href="README.md">← Back to Keybindings</a>
</p>
