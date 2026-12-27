# Neovim Plugin Configuration

Settings of the larger plugins. The list of all plugins, and when each one loads, is in
`src/neovim/plugins.lua`.

## Files

- `plugins/` - Complex plugin configs
  - `ai.lua` - CodeCompanion setup
  - `completion.lua` - Blink.cmp config
  - `markdown-editing.lua` - Markdown editing helpers (markdown.nvim)
  - `markdown-render.lua` - In-buffer markdown rendering (render-markdown.nvim)
  - `markdown-preview.lua` - Markdown browser preview (markdown-preview.nvim)
  - `minuet.lua` - Minuet AI inline completion
  - `snacks.lua` - Quality-of-life utilities
  - `snippets.lua` - LuaSnip config
  - `vimtex.lua` - LaTeX support

## Plugin Management

```vim
:Lazy              " Plugin manager UI
:Lazy sync         " Update all plugins
:Lazy profile      " Startup performance
```

## Key Plugins

### Essential (Always Loaded)

- **lazy.nvim** - Plugin manager
- **plenary.nvim** - Lua utilities
- **nvim-web-devicons** - File icons

### UI & Navigation

- **telescope.nvim** - Fuzzy finder (`<leader>ff`)
- **snacks.nvim** - Explorer, lazygit, zen mode, scratch buffers (`<leader>oe`)
- **lualine.nvim** - Status line
- **bufferline.nvim** - Tab line

### Code Intelligence

- **nvim-treesitter** - Syntax highlighting
- **blink.cmp** - Completion (6x faster than nvim-cmp)
- **nvim-lspconfig** - LSP setup
- **mason.nvim** - LSP installer

### Git Integration

- **gitsigns.nvim** - Git decorations
- **vim-fugitive** - Git commands
- **diffview.nvim** - Diff viewer

### AI Assistants

- **codecompanion.nvim** - AI chat and inline assist (local MLX/Ollama backends)
- **minuet-ai.nvim** - AI inline completion

## Performance Tips

### Lazy Loading

```lua
-- Load on event
event = "VeryLazy"

-- Load on command
cmd = "Telescope"

-- Load on filetype
ft = "python"

-- Load on keypress
keys = { "<leader>ff" }
```

### Common Issues

**Tab key conflicts**: Blink.cmp owns Tab. It accepts the selected menu entry, else jumps to the
next field of the snippet around the cursor, else accepts Minuet's ghost text, else indents.

**No snippets in the menu**: They are left out inside comments and strings, where a trigger is
usually just a word. `<C-l>` still expands one. In TeX and YAML, Enter takes a snippet only after
it was chosen with `<C-n>`/`<C-p>`.

**Snippets in related filetypes**: zsh and bash use the `sh` snippets, and TypeScript, JSX and TSX
use the `javascript` ones. The list is in `snippets.lua`.

**Snippet keys**: `<C-l>` expands or jumps forward, `<C-h>` jumps back, `<C-j>` and `<C-k>` cycle
through choices. They act on a snippet only while the cursor is on one of its lines. On other lines
`<C-h>` deletes a character and `<C-j>` starts a new line. `<C-k>` shows the signature, or starts a
digraph where no language server offers one. In normal mode `<leader>sl` lists the snippets of the
current filetype in a split.

**AI items in the menu**: Buffers with ghost text (Python, C++, Lua) get no AI items in the
completion menu, because the two would cancel each other's requests. `<leader>mt` turns ghost text
off in a buffer, which brings the menu items back.

**No AI in a file**: Minuet sends nothing from buffers whose name suggests secrets (`.env*`,
`*.env`, `*.pem`, `*.key`, `id_*`, `credentials*`, `.netrc`, `.npmrc`). The list is in
`minuet.lua`.

**MLX server**: `<leader>aX` starts `mlx_lm.server`. A message says when it answers, which takes as
long as loading the model (or downloading it), and another one when it stops.

**LaTeX packages that run commands** (minted, TikZ externalization): Builds run without shell
escape, so that a document cannot run commands. `src/language/README.md` shows how a project turns
it on.

**Scratch buffers**: `<CR>` runs the whole buffer, or the selected lines.

**No ghost text**: Minuet asks Ollama only while it answers on `localhost:11434`, and says so once
when it does not. A server started later is picked up within about 10 seconds.

**Slow startup**: Check with `:Lazy profile`. Plugins loading > 50ms should be lazy-loaded.

**Memory usage**: Disable semantic tokens if using > 500MB.

## Quick Reference

| Key          | Plugin        | Action        |
| ------------ | ------------- | ------------- |
| `<leader>ff` | Telescope     | Find files    |
| `<leader>fg` | Telescope     | Live grep     |
| `<leader>oe` | Snacks        | File explorer |
| `<leader>gg` | Snacks        | Lazygit UI    |
| `<leader>ac` | CodeCompanion | AI chat       |

In Markdown, `gs` toggles a style over a motion, and the style comes last: `gsiwb` makes a word
bold, `gssi` the line italic, and `gsc` turns a visual selection into code (`s` strikes through).

See `plugins.lua` at `src/neovim/plugins.lua` for full specifications.
