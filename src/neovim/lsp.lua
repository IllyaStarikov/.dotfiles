--------------------------------------------------------------------------------
-- lsp.lua - Language Server Protocol configuration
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

  -- No work config took over: there is none, it declined, or it failed. work-init.lua sets this
  -- flag on every work machine before that is known, and :WorkStatus reports it.
  vim.g.work_lsp_override = nil

  -- Use native vim.lsp.config API (Neovim 0.11+)
  -- nvim-lspconfig still provides default configs in lsp/ directory

  -- 1. Setup Mason for LSP management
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

  -- 2. LSP server configurations (using native vim.lsp.config API)

  -- Configure diagnostics with virtual text (inline error messages)
  -- Only configure once to prevent duplicates
  if not vim.g.diagnostics_configured then
    vim.g.diagnostics_configured = true

    vim.diagnostic.config({
      -- The "dotfiles/one_per_line" handler below draws the text instead
      virtual_text = false,
      ["dotfiles/one_per_line"] = true,
      signs = {
        text = {
          -- Escapes, because tools have silently dropped the bare glyphs from this file
          [vim.diagnostic.severity.ERROR] = "\u{f00d} ",
          [vim.diagnostic.severity.WARN] = "\u{f071} ",
          [vim.diagnostic.severity.HINT] = "\u{f0335} ",
          [vim.diagnostic.severity.INFO] = "\u{f05a} ",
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

    -- What each source shows now: bufnr -> diagnostic namespace -> diagnostics
    local shown = {}

    -- Draw the most severe diagnostic of each line, over all sources
    local function render(bufnr)
      if not vim.api.nvim_buf_is_loaded(bufnr) then
        return
      end
      vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)

      local prose = prose_filetypes[vim.bo[bufnr].filetype]
      local worst = {}
      for _, diagnostics in pairs(shown[bufnr] or {}) do
        for _, diagnostic in ipairs(diagnostics) do
          local skip = prose and diagnostic.severity > vim.diagnostic.severity.WARN
          local current = worst[diagnostic.lnum]
          if not skip and (not current or diagnostic.severity < current.severity) then
            worst[diagnostic.lnum] = diagnostic
          end
        end
      end

      for line, diagnostic in pairs(worst) do
        local msg = vim.split(diagnostic.message, "\n")[1]
        if vim.fn.strchars(msg) > 80 then
          msg = vim.fn.strcharpart(msg, 0, 77) .. "..."
        end

        -- pcall: the line may be gone by the time a source reports it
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

    -- As a handler the text follows vim.diagnostic: it goes away when diagnostics are disabled
    -- or hidden, and waits for the end of insert mode. Handlers run once per source.
    vim.diagnostic.handlers["dotfiles/one_per_line"] = {
      show = function(source, bufnr, diagnostics)
        shown[bufnr] = shown[bufnr] or {}
        shown[bufnr][source] = diagnostics
        render(bufnr)
      end,
      hide = function(source, bufnr)
        if shown[bufnr] and shown[bufnr][source] then
          shown[bufnr][source] = nil
          render(bufnr)
        end
      end,
    }
    vim.api.nvim_create_autocmd("BufWipeout", {
      group = vim.api.nvim_create_augroup("dotfiles_lsp_diag_text", { clear = true }),
      callback = function(args)
        shown[args.buf] = nil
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
    -- Disable semantic tokens for a server that doesn't properly support them
    -- This prevents errors when switching buffers with bufferline
    if client.name == "marksman" then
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
    local map = function(mode, lhs, rhs, desc, extra)
      if desc then
        desc = "[LSP] " .. desc
      end
      local opts = { buffer = bufnr, silent = true, noremap = true, desc = desc }
      vim.keymap.set(mode, lhs, rhs, vim.tbl_extend("force", opts, extra or {}))
    end
    local jump = function(count)
      vim.diagnostic.jump({
        count = count,
        on_jump = function(_, buffer)
          vim.diagnostic.open_float({ bufnr = buffer, scope = "cursor", focus = false })
        end,
      })
    end

    -- Keybindings for LSP features:
    map("n", "gd", buf.definition, "Go to definition")
    map("n", "gD", buf.declaration, "Go to declaration")
    map("n", "gi", buf.implementation, "Go to implementation")
    -- Without nowait gr would wait for 'timeoutlen', because Neovim maps grn, gra, grr, gri, grt
    -- and grx. Those are out of reach in these buffers: use <F2>, <F4>, gr and gi.
    map("n", "gr", buf.references, "Find references", { nowait = true })
    -- In TeX buffers K stays with VimTeX, which opens the documentation of the package.
    if client.name ~= "texlab" then
      map("n", "K", buf.hover, "Hover documentation")
    end
    map("n", "<F2>", buf.rename, "Rename symbol")
    map("n", "<F4>", buf.code_action, "Code actions")
    map("n", "gl", vim.diagnostic.open_float, "Show diagnostics") -- Show diagnostics in floating window
    map("n", "[d", function()
      jump(-1)
    end, "Prev diagnostic")
    map("n", "]d", function()
      jump(1)
    end, "Next diagnostic")
  end

  -- Enable language servers only if they exist
  local servers = {
    pyright = {
      -- The nearest Python project, else the repository. Never the home directory: it holds a
      -- link to the global pyproject.toml. A list in root_markers cannot leave a directory out.
      root_dir = function(bufnr, on_dir)
        local home = vim.uv.fs_realpath(vim.env.HOME)
        for _, markers in ipairs({
          { "pyrightconfig.json" }, -- Most specific marker first
          { "pyproject.toml", "setup.py", "setup.cfg", "requirements.txt", "Pipfile" },
          { ".git" },
        }) do
          local root = vim.fs.root(bufnr, function(name, path)
            return vim.tbl_contains(markers, name) and vim.uv.fs_realpath(path) ~= home
          end)
          if root then
            return on_dir(root)
          end
        end
        on_dir(nil) -- a single file still gets the server
      end,
      -- Without a root Neovim would fall back to the markers of nvim-lspconfig, which match there
      root_markers = {},
      settings = {
        python = {
          analysis = {
            autoSearchPaths = true,
            useLibraryCodeForTypes = true,
            diagnosticMode = "workspace",
            typeCheckingMode = "basic",
            -- Add completion-specific settings
            autoImportCompletions = true,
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
      -- The nearest of the first group, else the repository. No .clang-format: the global one
      -- is linked into the home directory, which would become the root of every project.
      root_markers = {
        {
          ".clangd",
          ".clang-tidy",
          "compile_commands.json",
          "compile_flags.txt",
          "configure.ac",
        },
        ".git",
      },
    },
    -- Grammar/style checker for prose. Spell checking is left to Neovim's
    -- native spell (undercurls); sentence capitalization is too noisy for
    -- notes. Diagnostics arrive as hints -> underline only in prose buffers
    -- (see prose_filetypes), never end-of-line text.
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
          runtime = { version = "LuaJIT" },
          diagnostics = { globals = { "vim" } },
          workspace = {
            -- Not every plugin on 'runtimepath': the server would index them all for any Lua file
            library = { vim.env.VIMRUNTIME, "${3rd}/luv/library" },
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
          -- A list, unlike the map from URL to file pattern that yamlls reads
          schemas = {
            {
              fileMatch = { "package.json" },
              url = "https://json.schemastore.org/package.json",
            },
            {
              fileMatch = { "tsconfig*.json" },
              url = "https://json.schemastore.org/tsconfig.json",
            },
            {
              fileMatch = { ".eslintrc", ".eslintrc.json" },
              url = "https://json.schemastore.org/eslintrc.json",
            },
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
    -- Not for plain JavaScript, TypeScript or XML: emmet offers a tag for any word, so
    -- accepting a completion would turn `const total` into `const <total></total>`.
    emmet_ls = {
      filetypes = {
        "html",
        "css",
        "scss",
        "javascriptreact",
        "typescriptreact",
        "haml",
        "pug",
        "slim",
        "sass",
        "less",
      },
    },
    lemminx = {}, -- XML
    cmake = {},
    bashls = {
      filetypes = { "sh", "bash", "zsh" },
      settings = {
        bashIde = {
          -- "ShellCheck only supports sh/bash/dash/ksh", which it reports for a zsh shebang
          shellcheckArguments = "-e SC1071",
        },
      },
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
    taplo = {
      -- Without a root taplo reports every file as excluded, so a file outside a repository gets
      -- its own directory.
      root_dir = function(bufnr, on_dir)
        local name = vim.api.nvim_buf_get_name(bufnr)
        local root = vim.fs.root(bufnr, { ".taplo.toml", "taplo.toml", ".git" })
        on_dir(root or (name ~= "" and vim.fs.dirname(name) or nil))
      end,
      settings = {
        evenBetterToml = {
          schema = {
            -- taplo 0.10.0 cannot read the current catalog of SchemaStore, so each file that
            -- should be validated needs an entry: a regular expression for its URL.
            associations = {
              ["/Cargo\\.toml$"] = "https://json.schemastore.org/cargo.json",
              ["/pyproject\\.toml$"] = "https://json.schemastore.org/pyproject.json",
            },
          },
        },
      },
    },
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
      filetypes = { "swift" }, -- clangd serves C, C++ and Objective-C
    } or nil,
  }

  -- An on_attach in the "*" config would be replaced by the one that nvim-lspconfig sets for
  -- pyright, clangd, texlab, ts_ls and rust_analyzer. The event reaches every client, so leave
  -- out those that plugins start themselves: their buffers have mappings of their own.
  vim.api.nvim_create_autocmd("LspAttach", {
    group = vim.api.nvim_create_augroup("dotfiles_lsp_attach", { clear = true }),
    callback = function(args)
      local client = vim.lsp.get_client_by_id(args.data.client_id)
      if client and vim.lsp.is_enabled(client.name) then
        on_attach(client, args.buf)
      end
    end,
  })

  -- Setup global defaults for all LSP clients
  vim.lsp.config("*", {
    capabilities = capabilities,

    -- Bound the exit path. The default (false) means Nvim sends "shutdown"
    -- and then NEVER force-stops a server that ignores it; vim.lsp's
    -- VimLeavePre handler sits in vim.wait() draining whatever that server
    -- keeps sending, and Neovim never exits. A wedged server did exactly
    -- this once and grew the process to 31GB over 36 days before it was
    -- killed by hand. A number gives the server that many ms to shut down
    -- gracefully, then hard-terminates it. See :h vim.lsp.ClientConfig.
    exit_timeout = 500,
  })

  -- Setup all configured servers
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
