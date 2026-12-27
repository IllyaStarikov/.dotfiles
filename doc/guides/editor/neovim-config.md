# Neovim Configuration Structure

> **Where things are, in which order they load, and how to add something**

The configuration is in `src/neovim`, and `~/.config/nvim` is a link to it. It needs Neovim 0.12 or
later.

## Files

```
~/.dotfiles/src/neovim/
├── README.md         # Overview, with solutions to common problems
├── init.lua          # Entry point, loads the files below
├── core/             # Basic options, which need no plugin
├── ui.lua            # Appearance, and the theme that the theme command selected
├── keymaps.lua       # Leader key, loads keymaps/
├── keymaps/          # Mappings by topic, and KEYMAPS.md with all keys
├── autocmds.lua      # Indentation by filetype, templates for new files, Markdown settings
├── plugins.lua       # Every plugin: when it loads, its keys, and the settings of the small ones
├── plugins/          # Settings of the larger plugins
├── lazy-lock.json    # The version of each plugin
├── lsp.lua           # Language servers and diagnostics
├── telescope.lua     # Telescope settings
├── gitsigns.lua      # Gitsigns settings, and the keys for hunks
├── commands.lua      # Commands
├── fixy.lua          # Formatting with src/scripts/fixy
├── snippets/         # Snippets, one file for each filetype
├── lua/              # :checkhealth dotfiles
├── error-handler.lua # Shows errors of background work with their traceback
├── logging.lua       # Debug log, off unless NVIM_LOG_LEVEL turns it on
├── utils.lua         # Functions that several files use
├── work-init.lua     # Recognizes a work machine
├── work.lua          # Loads the settings of the company
└── lsp/              # Language server settings for work machines
```

The directories with several files have a README of their own.

## Startup

1. `init.lua` checks the version of Neovim. An older one gets the basic options and an error.
2. `work-init.lua` finds out whether this is a work machine.
3. `core/`, `ui.lua`, `keymaps.lua`, `autocmds.lua`, `plugins.lua`, `commands.lua` and `fixy.lua`
   run in this order. The language servers are set up together with the plugins.
4. `work.lua` loads the settings of the company, on a work machine only.

A file that fails does not stop the others. `:lua =vim.g.dotfiles_load_errors` lists what failed
and why.

## Options

Some that differ from the defaults:

| Option           | Value         | Set in                 |
| ---------------- | ------------- | ---------------------- |
| `clipboard`      | `unnamedplus` | `core/options.lua`     |
| `updatetime`     | `300`         | `core/options.lua`     |
| `timeoutlen`     | `500`         | `core/options.lua`     |
| `expandtab`      | on            | `core/indentation.lua` |
| `shiftwidth`     | `2`           | `core/indentation.lua` |
| `undofile`       | on            | `core/backup.lua`      |
| `swapfile`       | off           | `core/backup.lua`      |
| `relativenumber` | on            | `ui.lua`               |

`autocmds.lua` changes the indentation for some filetypes, for example to four spaces in Python.
To see where an option comes from, start Neovim with `nvim -V1` and run `:verbose set shiftwidth?`.

## Plugins

lazy.nvim installs and loads them. The most important ones:

| For             | Plugins                                                    |
| --------------- | ---------------------------------------------------------- |
| Finding         | telescope.nvim                                             |
| Files, terminal | snacks.nvim                                                |
| Completion      | blink.cmp, LuaSnip, friendly-snippets                      |
| Languages       | nvim-lspconfig, mason.nvim, nvim-treesitter, vimtex        |
| Git             | gitsigns.nvim, vim-fugitive, diffview.nvim                 |
| AI              | codecompanion.nvim, minuet-ai.nvim                         |
| Debugging       | nvim-dap, nvim-dap-ui                                      |
| Appearance      | tokyonight.nvim, lualine.nvim, bufferline.nvim             |
| Markdown        | render-markdown.nvim, markdown.nvim, markdown-preview.nvim |

`:Lazy` shows all of them and their versions, and `:Lazy profile` how long each took to load.

## Commands

Some of the commands that this configuration adds:

| Command            | What it does                                                         |
| ------------------ | -------------------------------------------------------------------- |
| `:Fixy`            | Format the current file with fixy, as `<leader>cf` does              |
| `:FixyAuto`        | Toggle formatting on every save (auto-format), which is off at start |
| `:FormatJSON`      | Format a JSON file                                                   |
| `:DiffSaved`       | Show the diff between the buffer and the saved file                  |
| `:BufOnly`         | Delete all buffers except the current one and unsaved ones           |
| `:CopyPath`        | Copy the full path of the file to the clipboard                      |
| `:CopyRelPath`     | Copy its relative path to the clipboard                              |
| `:ProjectRoot`     | Change to the root directory of the project                          |
| `:MakePicker`      | Pick a make target and run it                                        |
| `:Messages`        | Show the messages in a buffer                                        |
| `:ReloadTheme`     | Reload the theme                                                     |
| `:ReloadConfig`    | Restart Neovim, to load a changed configuration                      |
| `:MasonUpgradeAll` | Upgrade all packages that Mason installed                            |

Neovim's own `:lsp restart` restarts the language servers of the current buffer.

## Adding Something

### A Plugin

Add it to the list in `plugins.lua`:

```lua
{
  "author/plugin-name",
  event = "VeryLazy", -- after startup; or cmd, ft or keys
  opts = {}, -- passed to the plugin's setup()
},
```

Without `event`, `cmd`, `ft` or `keys` it loads at every start. The next start installs it and
writes its version to `lazy-lock.json`, which belongs in the commit. `:Lazy sync` is not needed: it
also updates every other plugin.

### A Key

Add it to the file in `keymaps/` that fits, or to the `keys` of the plugin in `plugins.lua`, but not
to both. The [keymaps README](../../../src/neovim/keymaps/README.md) has the rules, and which table
to update.

### A Language Server

1. Add it to the `servers` table in `lsp.lua`, under the name that nvim-lspconfig uses. `{}` is
   enough when its defaults fit:

   ```lua
   new_server = {
     settings = {},
   },
   ```

2. Add the same name to `M.mason_servers` at the end of the file. Mason installs it at the next
   start. Leave it out only when the server comes from somewhere else, as the one for Swift does
   with Xcode.

### A Snippet

Add it to the file in `snippets/` that has the name of the filetype. The
[Snippets guide](snippets.md) shows how.

## Work Machines

The settings of a company are in the private repository. `.dotfiles.private/config/hosts.json` maps
hostnames to a profile, the name of a directory in `companies/`. On a machine with a profile, Neovim
runs `companies/<profile>/work_nvim.lua` at the end of the startup and adds the plugins in
`companies/<profile>/neovim/<profile>-plugins.lua`. Both files are optional. The company can also
take over the setup of the language servers. CodeCompanion and Minuet do not load there.

`:WorkStatus` shows the profile, and `:WorkReload` loads its settings again.

## Finding a Problem

| Question                               | Where to look                                     |
| -------------------------------------- | ------------------------------------------------- |
| Is something missing or broken?        | `:checkhealth dotfiles`                           |
| Why does the language server not work? | `:checkhealth vim.lsp`, then `:Mason`             |
| Why is the start slow?                 | `nvim --startuptime startup.log`, `:Lazy profile` |
| What maps this key?                    | `:verbose map <key>`                              |

`NVIM_LOG_LEVEL=DEBUG nvim` writes a log to `~/.local/state/nvim/work-debug.log`, and adds
`DebugViewLog` to the commands.

---

<p align="center">
  <a href="../README.md">← Back to Guides</a>
</p>
