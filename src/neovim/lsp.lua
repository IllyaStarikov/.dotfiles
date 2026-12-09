--------------------------------------------------------------------------------
-- lsp/servers.lua - Language Server Protocol configuration
--
-- DESCRIPTION:
--   Configures LSP servers for various programming languages. Integrates with
--   blink.cmp for completion and Mason for server management. Supports work-
--   specific overrides for Google and Garmin environments.
--
-- SERVERS:
--   Python:     pyright
--   C/C++:      clangd
--   Lua:        lua_ls
--   JavaScript: ts_ls
--   Rust:       rust_analyzer
--   Go:         gopls
--   LaTeX:      texlab
--   And more...
--
-- FEATURES:
--   - Automatic server installation via Mason
--   - Work-specific override support
--   - Blink.cmp completion integration
--   - Consistent keybindings across servers
--   - Format on save for supported languages
--
-- USAGE:
--   Called automatically from plugins configuration:
--   require("lsp").setup()
--
-- KEYBINDINGS (when LSP attached):
--   gd         - Go to definition
--   gr         - Find references
--   K          - Hover documentation
--   <F2>       - Rename symbol
--   <F4>       - Code actions
--   gl         - Show diagnostics
--
-- WORK OVERRIDES:
--   Google machines: Uses CiderLSP instead of standard servers
--   Garmin machines: Uses clangd with Whitesmiths style
--------------------------------------------------------------------------------

-- LSP Setup with blink.cmp integration
-- Returns: nil (modifies global LSP configuration)
local function setup_lsp()
  -- Try to use debug logging if available
  local logging = nil
  pcall(function()
    logging = require("logging")
  end)

  -- Check for private work-specific LSP overrides
  -- The override file handles machine detection and routing to company configs
  local override_path = vim.g.dotfiles .. "/.dotfiles.private/lib/lsp-override.lua"
  if vim.fn.filereadable(override_path) == 1 then
    if logging then
      logging.info("LSP", "Found LSP override at: " .. override_path)
    end

    -- Use pcall to handle any errors in the override file
    local ok, override = pcall(dofile, override_path)
    if ok and override and override.setup then
      if logging then
        logging.info("LSP", "Attempting work-specific LSP setup")
      end

      local setup_ok, result = pcall(override.setup)
      if setup_ok then
        -- If override returns true, it means a work config is handling everything
        if result == true then
          if logging then
            logging.info("LSP", "Work-specific LSP configuration active")
          end
          return -- Exit early, work config handles all LSP setup
        end
      else
        -- Log error if debug mode is enabled
        local err_msg = "LSP override error: " .. tostring(result)
        if logging then
          logging.error("LSP", err_msg)
        elseif vim.env.NVIM_DEBUG or vim.env.NVIM_DEBUG_WORK then
          vim.notify(err_msg, vim.log.levels.WARN)
        end
      end
    elseif not ok then
      if logging then
        logging.error("LSP", "Failed to load override: " .. tostring(override))
      end
    end
  else
    if logging then
      logging.debug("LSP", "No LSP override found, using standard configuration")
    end
  end

  -- Use native vim.lsp.config API (Neovim 0.11+)
  -- nvim-lspconfig still provides default configs in lsp/ directory

  -- 1. Setup Mason for LSP management (skip if work override is active)
  if not vim.g.work_lsp_override then
    require("mason").setup({
      ui = {
        border = "rounded",
        icons = {
          package_installed = "✓",
          package_pending = "➜",
          package_uninstalled = "✗",
        },
      },
    })

    require("mason-lspconfig").setup({
      -- Ensure these servers are installed
      -- Note: sourcekit (Swift) must be installed via Xcode, not Mason
      -- Note: solargraph (Ruby) may fail if system Ruby is too old
      ensure_installed = {
        -- keep-sorted start
        "bashls", -- Bash/Shell
        "clangd", -- C/C++
        "cmake", -- CMake
        "cssls", -- CSS
        "dockerls", -- Docker
        "emmet_ls", -- Emmet for HTML/CSS
        "gopls", -- Go
        "harper_ls", -- Grammar/style for prose (markdown, git commits)
        "html", -- HTML
        "jsonls", -- JSON
        "lemminx", -- XML
        "lua_ls", -- Lua
        "marksman", -- Markdown
        "perlnavigator", -- Perl
        "pyright", -- Python
        "rust_analyzer", -- Rust
        -- "solargraph", -- Ruby (commented out - install via gem install solargraph instead)
        -- sourcekit removed - not available in Mason, configured separately below
        "taplo", -- TOML
        "texlab", -- LaTeX
        "ts_ls", -- TypeScript/JavaScript
        "yamlls", -- YAML
        "zls", -- Zig (can be used for assembly)
        -- keep-sorted end
      },
      -- Disable automatic server setup to prevent duplicates.
      -- (v2 of mason-lspconfig only knows ensure_installed and
      -- automatic_enable; the old automatic_installation/handlers keys
      -- were removed.)
      automatic_enable = false,
    })
  end

  -- 2. LSP server configurations (using native vim.lsp.config API)

  -- Configure diagnostics with virtual text (inline error messages)
  -- Only configure once to prevent duplicates
  if not vim.g.diagnostics_configured then
    vim.g.diagnostics_configured = true

    -- First, disable virtual text to prevent default display
    vim.diagnostic.config({
      virtual_text = false,
      signs = {
        text = {
          [vim.diagnostic.severity.ERROR] = " ",
          [vim.diagnostic.severity.WARN] = " ",
          [vim.diagnostic.severity.HINT] = "󰌵 ",
          [vim.diagnostic.severity.INFO] = " ",
        },
      },
      underline = true,
      update_in_insert = false,
      severity_sort = true,
      float = {
        border = "rounded",
        source = true, -- always show diagnostic source
        header = "",
        prefix = "",
      },
    })

    -- Create a namespace for our custom virtual text
    local ns = vim.api.nvim_create_namespace("custom_diagnostic_vtext")

    -- Prose filetypes keep INFO/HINT diagnostics (grammar nits from
    -- harper-ls) on the subtle channels only — underline and signs — so
    -- writing never grows trailing gray text mid-sentence.
    local prose_filetypes = { markdown = true, gitcommit = true, text = true }

    -- Custom handler that shows only one diagnostic per line (scoped to current buffer)
    local function show_diagnostic_virtual_text()
      local bufnr = vim.api.nvim_get_current_buf()

      -- Clear previous virtual text for current buffer only
      vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
      local diagnostics = vim.diagnostic.get(bufnr)
      local prose = prose_filetypes[vim.bo[bufnr].filetype]

      -- Group diagnostics by line
      local line_diagnostics = {}
      for _, diagnostic in ipairs(diagnostics) do
        local skip = prose and diagnostic.severity > vim.diagnostic.severity.WARN
        local line = diagnostic.lnum
        if
          not skip
          and (not line_diagnostics[line] or diagnostic.severity < line_diagnostics[line].severity)
        then
          line_diagnostics[line] = diagnostic
        end
      end

      -- Display virtual text for the most severe diagnostic on each line
      for line, diagnostic in pairs(line_diagnostics) do
        local msg = diagnostic.message
        -- Truncate long messages
        if #msg > 80 then
          msg = msg:sub(1, 77) .. "..."
        end

        -- Add virtual text with extra spacing
        pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, line, 0, {
          virt_text = {
            {
              "  ● " .. msg,
              "DiagnosticVirtualText" .. vim.diagnostic.severity[diagnostic.severity],
            },
          },
          virt_text_pos = "eol",
          hl_mode = "combine",
        })
      end
    end

    -- Update virtual text on diagnostic change and on focus/buffer entry.
    -- Both registrations live in a named augroup with `clear = true` so
    -- they're idempotent (LSP setup may run more than once during plugin
    -- reload) — otherwise we accrue duplicate callbacks and the diagnostic
    -- virtual text flickers as each handler races to render.
    local diag_group = vim.api.nvim_create_augroup("dotfiles_lsp_diag_redraw", { clear = true })
    vim.api.nvim_create_autocmd("DiagnosticChanged", {
      group = diag_group,
      callback = function()
        show_diagnostic_virtual_text()
      end,
    })
    vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter" }, {
      group = diag_group,
      callback = function()
        show_diagnostic_virtual_text()
      end,
    })
  end

  -- Capabilities for blink.cmp integration
  local capabilities = vim.lsp.protocol.make_client_capabilities()

  -- Enhance capabilities with blink.cmp if available
  local blink_ok, blink = pcall(require, "blink.cmp")
  if blink_ok then
    capabilities = blink.get_lsp_capabilities()
  end

  -- Disable file watching to prevent EMFILE errors on macOS
  -- LSP servers create too many file watchers which hits system limits
  capabilities.workspace = capabilities.workspace or {}
  capabilities.workspace.didChangeWatchedFiles = { dynamicRegistration = false }

  -- Simple on_attach function for LSP keybindings
  local on_attach = function(client, bufnr)
    -- Disable semantic tokens for servers that don't properly support it
    -- This prevents errors when switching buffers with bufferline
    if client.name == "clangd" or client.name == "pyright" or client.name == "marksman" then
      client.server_capabilities.semanticTokensProvider = nil
    end

    -- Configure inlay hints if supported
    if vim.lsp.inlay_hint and client:supports_method("textDocument/inlayHint") then
      pcall(function()
        -- Disable inlay hints by default
        -- Parameters: enable(boolean, filter_table)
        vim.lsp.inlay_hint.enable(false, { bufnr = bufnr })
      end)
    end

    -- Enable document highlight on cursor hold
    if client.server_capabilities.documentHighlightProvider then
      local group = vim.api.nvim_create_augroup("lsp_document_highlight", { clear = false })
      vim.api.nvim_clear_autocmds({ buffer = bufnr, group = group })

      vim.api.nvim_create_autocmd({ "CursorHold", "CursorHoldI" }, {
        buffer = bufnr,
        group = group,
        callback = function()
          -- Wrap in pcall to handle servers that might temporarily not support the method
          local ok, _ = pcall(vim.lsp.buf.document_highlight)
          if not ok then
            -- Silently ignore errors - server might be busy or temporarily unavailable
            return
          end
        end,
      })

      vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
        buffer = bufnr,
        group = group,
        callback = vim.lsp.buf.clear_references,
      })
    end

    local buf = vim.lsp.buf -- alias for convenience
    local map = function(mode, lhs, rhs, desc)
      if desc then
        desc = "[LSP] " .. desc
      end
      vim.keymap.set(mode, lhs, rhs, {
        buffer = bufnr,
        silent = true,
        noremap = true,
        desc = desc,
      })
    end

    -- Keybindings for LSP features:
    map("n", "gd", buf.definition, "Go to definition")
    map("n", "gD", buf.declaration, "Go to declaration")
    map("n", "gi", buf.implementation, "Go to implementation")
    map("n", "gr", buf.references, "Find references")
    map("n", "K", buf.hover, "Hover documentation")
    map("n", "<F2>", buf.rename, "Rename symbol")
    map("n", "<F4>", buf.code_action, "Code actions")
    map("n", "gl", vim.diagnostic.open_float, "Show diagnostics") -- Show diagnostics in floating window
    map("n", "[d", function()
      vim.diagnostic.jump({ count = -1, float = true })
    end, "Prev diagnostic")
    map("n", "]d", function()
      vim.diagnostic.jump({ count = 1, float = true })
    end, "Next diagnostic")
  end

  -- Enable language servers only if they exist
  local servers = {
    pyright = {
      -- Prevent pyright from using home directory as workspace root
      -- Note: ~/pyproject.toml exists for global ruff config, which breaks default detection
      -- Root markers searched in order; first match wins
      root_markers = {
        "pyrightconfig.json", -- Most specific marker first
        "setup.py",
        "setup.cfg",
        "requirements.txt",
        "Pipfile",
        -- pyproject.toml excluded to avoid matching ~/pyproject.toml
        ".git",
      },
      settings = {
        python = {
          analysis = {
            autoSearchPaths = true,
            useLibraryCodeForTypes = true,
            diagnosticMode = "workspace",
            typeCheckingMode = "basic",
            -- Add completion-specific settings
            autoImportCompletions = true,
            completeFunctionParens = true,
          },
        },
      },
    },
    clangd = {
      -- Minimal configuration for clangd
      cmd = {
        "clangd",
        "--background-index",
        "--completion-style=detailed",
        "--header-insertion=iwyu",
        "--clang-tidy=false", -- Disable clang-tidy for better performance
      },
      filetypes = { "c", "cpp", "objc", "objcpp", "cuda", "proto" },
      -- Root markers for project detection
      root_markers = {
        ".clangd",
        ".clang-tidy",
        ".clang-format",
        "compile_commands.json",
        "compile_flags.txt",
        "configure.ac",
        ".git",
      },
      single_file_support = true,
    },
    -- Grammar/style checker for prose. Spell checking is left to Neovim's
    -- native spell (undercurls); sentence capitalization is too noisy for
    -- notes. Diagnostics arrive as hints -> underline only in prose buffers
    -- (see show_diagnostic_virtual_text), never end-of-line text.
    harper_ls = {
      filetypes = { "markdown", "gitcommit" },
      settings = {
        ["harper-ls"] = {
          userDictPath = vim.g.dotfiles .. "/.dotfiles.private/config/spell/harper-dict.txt",
          diagnosticSeverity = "hint",
          linters = {
            SpellCheck = false,
            SentenceCapitalization = false,
          },
        },
      },
    },
    marksman = {},
    texlab = {},
    lua_ls = {
      settings = {
        Lua = {
          diagnostics = { globals = { "vim" } },
          workspace = {
            library = vim.api.nvim_list_runtime_paths(),
            checkThirdParty = false,
          },
          telemetry = { enable = false },
        },
      },
    },
    ts_ls = {
      settings = {
        typescript = {
          inlayHints = {
            includeInlayParameterNameHints = "all",
            includeInlayParameterNameHintsWhenArgumentMatchesName = false,
            includeInlayFunctionParameterTypeHints = true,
            includeInlayVariableTypeHints = true,
            includeInlayPropertyDeclarationTypeHints = true,
            includeInlayFunctionLikeReturnTypeHints = true,
            includeInlayEnumMemberValueHints = true,
          },
        },
      },
    },
    rust_analyzer = {
      settings = {
        ["rust-analyzer"] = {
          -- checkOnSave became a plain boolean; the command moved to check.*
          check = {
            command = "clippy",
          },
        },
      },
    },
    gopls = {
      settings = {
        gopls = {
          analyses = {
            unusedparams = true,
          },
          staticcheck = true,
        },
      },
    },
    dockerls = {
      settings = {
        docker = {
          languageserver = {
            formatter = {
              ignoreMultilineInstructions = true,
            },
          },
        },
      },
    },
    yamlls = {
      settings = {
        yaml = {
          schemas = {
            ["https://json.schemastore.org/github-workflow.json"] = "/.github/workflows/*",
            ["https://raw.githubusercontent.com/compose-spec/compose-spec/master/schema/compose-spec.json"] = "docker-compose*.yml",
          },
          format = {
            enable = true,
          },
        },
      },
    },
    jsonls = {
      settings = {
        json = {
          validate = { enable = true },
          format = { enable = true },
          schemas = {
            ["https://json.schemastore.org/package.json"] = "package.json",
            ["https://json.schemastore.org/tsconfig.json"] = "tsconfig*.json",
            ["https://json.schemastore.org/eslintrc.json"] = ".eslintrc*",
          },
        },
      },
    },
    html = {
      settings = {
        html = {
          format = {
            enable = true,
            wrapLineLength = 100,
            unformatted = "wbr",
          },
          validate = {
            scripts = true,
            styles = true,
          },
        },
      },
    },
    cssls = {
      settings = {
        css = {
          validate = true,
          lint = {
            unknownAtRules = "ignore",
          },
        },
        scss = {
          validate = true,
          lint = {
            unknownAtRules = "ignore",
          },
        },
        less = {
          validate = true,
          lint = {
            unknownAtRules = "ignore",
          },
        },
      },
    },
    emmet_ls = {
      filetypes = {
        "html",
        "css",
        "scss",
        "javascript",
        "javascriptreact",
        "typescript",
        "typescriptreact",
        "haml",
        "xml",
        "xsl",
        "pug",
        "slim",
        "sass",
        "less",
      },
    },
    lemminx = {}, -- XML
    cmake = {
      settings = {
        cmake = {
          configProvider = {
            enableSnippets = true,
          },
        },
      },
    },
    bashls = {
      filetypes = { "sh", "bash", "zsh" },
    },
    zls = {}, -- Zig/Assembly
    solargraph = (function()
      -- Prefer rbenv/rvm shims so the LSP picks up the project's Ruby
      -- version (system solargraph is the last-resort fallback). The binary
      -- must be resolved EAGERLY: with vim.lsp.config, a `cmd` function must
      -- return an RPC client object (not argv), so returning {bin, "stdio"}
      -- from a function crashes LSP startup for every Ruby file.
      local bin = "solargraph"
      for _, candidate in ipairs({
        vim.fn.expand("~/.rbenv/shims/solargraph"),
        vim.fn.expand("~/.rvm/shims/solargraph"),
      }) do
        if vim.fn.executable(candidate) == 1 then
          bin = candidate
          break
        end
      end
      return {
        cmd = { bin, "stdio" },
        settings = {
          solargraph = {
            diagnostics = true,
            formatting = true,
          },
        },
      }
    end)(),
    taplo = {}, -- TOML
    perlnavigator = {
      settings = {
        perlnavigator = {
          perlPath = "perl",
          enableWarnings = true,
        },
      },
    },
    -- sourcekit must be installed via Xcode, not Mason
    -- Only configure if on macOS with Xcode installed
    sourcekit = vim.fn.has("mac") == 1 and {
      cmd = { "xcrun", "sourcekit-lsp" },
      filetypes = { "swift", "objc", "objcpp" },
      root_markers = {
        "Package.swift",
        "*.xcodeproj",
        "*.xcworkspace",
        ".git",
      },
    } or nil,
  }

  -- Setup global defaults for all LSP clients
  vim.lsp.config("*", {
    capabilities = capabilities,
    on_attach = on_attach,

    -- Bound the exit path. The default (false) means Nvim sends "shutdown"
    -- and then NEVER force-stops a server that ignores it; vim.lsp's
    -- VimLeavePre handler sits in vim.wait() draining whatever that server
    -- keeps sending, and Neovim never exits. A wedged server did exactly
    -- this once and grew the process to 31GB over 36 days before it was
    -- killed by hand. A number gives the server that many ms to shut down
    -- gracefully, then hard-terminates it. See :h vim.lsp.ClientConfig.
    exit_timeout = 500,
  })

  -- Setup all configured servers (skip if work override is active)
  if not vim.g.work_lsp_override then
    local servers_to_enable = {}

    for server, config in pairs(servers) do
      -- Skip nil configurations (e.g., sourcekit on non-Mac systems)
      if config then
        -- Configure the server with vim.lsp.config (Neovim 0.11+)
        -- nvim-lspconfig provides base configs in lsp/ directory
        vim.lsp.config(server, config)
        table.insert(servers_to_enable, server)
      end
    end

    -- Enable all configured servers
    vim.lsp.enable(servers_to_enable)
  end

  -- Note: vim.lsp.enable() handles server startup automatically.
  -- No manual FileType autocmd needed for clangd — it would cause duplicates.
end

-- Export module
local M = {}

-- Export setup function
M.setup = setup_lsp

-- Don't setup LSP immediately - let init.lua handle it after plugins are loaded
-- setup_lsp()

return M
