# Neovim Configuration

Modern Neovim setup with < 300ms startup, AI integration, and 51 plugins managed by lazy.nvim.

Requires Neovim 0.12 or newer. An older one shows an error and gets only the basic options in
`core/`.

## Features

- **Performance**: < 300ms startup, < 200MB RAM
- **AI Integration**: CodeCompanion chat + Minuet inline completion, local MLX/Ollama backends
- **Modern Editing**: Blink.cmp completion, Treesitter, 20+ LSPs
- **Beautiful UI**: TokyoNight theme synced with macOS appearance

## Directory Structure

```
src/neovim/
├── core/              # Core settings
│   ├── init.lua       # Module loader
│   ├── options.lua    # Editor options (incl. spellfile from the private repo)
│   ├── performance.lua # Speed optimizations
│   ├── backup.lua     # Backup/swap/undo settings
│   ├── folding.lua    # Code folding config
│   ├── indentation.lua # Tab/space settings
│   └── search.lua     # Search behavior
├── keymaps/           # Key binding definitions
│   ├── core.lua       # Essential mappings
│   ├── navigation.lua # Buffer, window, and file navigation
│   ├── editing.lua    # Text editing enhancements
│   ├── lsp.lua        # LSP and diagnostic mappings
│   ├── plugins.lua    # Plugin-specific mappings
│   └── debug.lua      # F5: run a Python file, or debug
├── plugins/           # Plugin configs
│   ├── ai.lua         # CodeCompanion setup
│   ├── completion.lua # Blink.cmp config
│   ├── init.lua       # Module notes
│   ├── markdown-editing.lua # Markdown editing helpers (markdown.nvim)
│   ├── markdown-render.lua  # In-buffer rendering (render-markdown.nvim)
│   ├── markdown-preview.lua # Browser preview (markdown-preview.nvim)
│   ├── minuet.lua     # Minuet AI inline completion
│   ├── snacks.lua     # Quality-of-life utilities (explorer, lazygit, zen, scratch)
│   ├── snippets.lua   # LuaSnip config
│   └── vimtex.lua     # LaTeX support
├── snippets/          # Language-specific snippets
├── lsp/               # Language server config for work machines
├── lua/dotfiles/health.lua # :checkhealth dotfiles
├── init.lua           # Entry point with path detection
├── autocmds.lua       # Autocommands, skeleton files, style-guide indentation
├── commands.lua       # Custom commands
├── error-handler.lua  # Error handling
├── fixy.lua           # Production auto-formatter
├── gitsigns.lua       # Git signs configuration
├── keymaps.lua        # Keymap module loader (sets leader, loads keymaps/*)
├── logging.lua        # Logging utilities (level via $NVIM_LOG_LEVEL)
├── lsp.lua            # LSP configurations (20+ servers)
├── plugins.lua        # Plugin specifications
├── telescope.lua      # Telescope configuration
├── ui.lua             # Theme and appearance
├── utils.lua          # Utility functions
├── work.lua           # Loads companies/<name>/work_nvim.lua; :WorkStatus, :WorkReload
└── work-init.lua      # Detects a work machine: $MACHINE_TYPE, else hosts.json
```

> **Config-loading gotcha**: `gitsigns.lua` and `telescope.lua` share their names
> with plugin Lua modules, and the plugin's runtimepath wins over the
> `package.path` entries `init.lua` adds. They are therefore loaded by explicit
> path (`dofile`) in `plugins.lua`, never via `require()`/`load_config()`.

## Quick Start

```bash
# Installation (plugins auto-install on first run). symlinks.sh does this too.
# -n: when the link already exists, replace it instead of adding a link inside this directory.
ln -sfn ~/.dotfiles/src/neovim ~/.config/nvim
nvim

# Health check
:checkhealth dotfiles  # This config: modules, tools, theme, debugging
:checkhealth           # Everything

# Plugin management
:Lazy              # Plugin manager UI
:Lazy profile      # Performance profiling
:Mason             # LSP installer
:MasonUpgradeAll   # Upgrade every outdated Mason package (:MasonUpdate only refreshes)
```

## Key Bindings

- `<leader>f` - Find (Telescope)
- `<leader>c` - Code (symbols, LSP, run)
- `<leader>g` - Git operations
- `<leader>a` - AI assistant (CodeCompanion)
- `<leader>o` - Open (explorer, terminal)
- `<C-p>` - Find files
- `K` - Hover documentation

Full reference: [keymaps/KEYMAPS.md](keymaps/KEYMAPS.md)

## Language Support

**Web**: TypeScript, JavaScript, HTML, CSS
**Systems**: Rust, C/C++, Go, Zig
**Scripting**: Python, Ruby, Bash, Lua
**Data**: YAML, TOML, JSON, XML
**Docs**: Markdown, LaTeX

## Treesitter

The `nvim-treesitter` spec is pinned to the **main** branch (the repo's default
branch is the legacy master, which uses a removed API). On main there are no
highlight/indent modules: parsers are installed with
`require("nvim-treesitter").install({...})` and highlighting is enabled
per-buffer by a `FileType` autocmd calling `vim.treesitter.start()` (see the
spec in `plugins.lua`). Parser builds require the `tree-sitter` CLI
(`brew install tree-sitter-cli`) plus a C compiler. Markdown folds
intentionally come from the runtime ftplugin (`g.markdown_folding`, see
`core/folding.lua`), not treesitter.

## AI Features

- **CodeCompanion**: chat, inline assistance, and code actions (`<leader>a*`)
- **Minuet**: AI inline completion suggestions
- **Backends**: local MLX server or Ollama (`<leader>aM` / `<leader>aO`),
  model size switching via `<leader>a1`-`a3`
- **Commands**: `:AIInfo` lists them. On a work machine neither plugin loads, and these commands
  and the `<leader>a` keys do not exist.

## Performance

- Lazy loading with event triggers
- Disabled unused providers (saves 70ms)
- Async operations
- Profile with `:Lazy profile` and `nvim --startuptime /tmp/startup.log`

## Auto-Formatting (fixy.lua)

Silent, robust formatting integrated with the repo-wide `fixy` formatter:

```vim
:Fixy          " Format current file
:Format        " The same, with a message when it starts and when it ends
:FixyAuto      " Toggle auto-format
:FixyStatus    " Show status
:FixyDebug     " Toggle debug mode
```

- Both work on the file on disk, so they save the buffer first.
- `u` undoes a format in one step, and the next `u` the edit before it.
- A buffer that is edited or saved while the formatter runs is left alone, with a warning.
- `:Fixy` stops after five seconds. `:Format` has no limit, and can run one step of `fixy` alone:
  `:Format trailing`, `tabs`, `quotes` or `formatters`.

## Customization

- Add plugin specs in `plugins.lua`, complex configs in `plugins/`
- Configure LSPs in `lsp.lua`
- Custom keymaps in `keymaps/`
- Work overrides via `.dotfiles.private/`
- Words added with `zg` go to `.dotfiles.private/config/spell/`, or to `spell/` in
  `:echo stdpath("data")` when there is no private repo

## Troubleshooting

**Slow startup**: `:Lazy profile` to identify slow plugins

**LSP issues**: `:checkhealth vim.lsp` for the servers, `:Mason` for what is installed

**Completion not working**: Check `:lua =vim.lsp.get_clients()`

**Theme issues**: `:ReloadTheme` applies the theme that the `theme` command wrote to
`~/.config/theme/current-theme.sh`; running instances follow that file by themselves. A warning
says why a colorscheme could not be generated, such as a missing `jq` or a broken `colors.json`

**Treesitter issues**: `:checkhealth nvim-treesitter`; `:TSReset` resets the
current buffer; `:TSLog` shows installer logs

**Part of the config is missing**: `:lua =vim.g.dotfiles_load_errors` lists the modules that
failed to load, with the reason

**Debug logging**: start with `NVIM_LOG_LEVEL=DEBUG nvim`; logs go to `work-debug.log` in
`:echo stdpath("state")`, normally `~/.local/state/nvim/` (see `logging.lua`)

## Lessons Learned

- Blink.cmp is much faster than nvim-cmp
- Disabling unused providers (ruby, node, perl) saves 70ms
- Lazy loading after `VeryLazy` event prevents UI blocking
- Work detection via hostname prevents config conflicts
- Never name a config module after a plugin's Lua module (see gotcha above)

## Related Documentation

- [Plugin List](plugins/README.md)
- [Keymaps Guide](keymaps/README.md)
- [Core Settings](core/README.md)
- [Snippets](snippets/README.md)
- [Main Dotfiles](../../README.md)
