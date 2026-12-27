--
-- minuet.lua
-- AI inline completion with dual providers: Ollama (local) + Claude (cloud)
-- Virtual text (ghost text) is the primary frontend. The blink.cmp source serves the buffers
-- without it (see completion.lua): a request from one frontend cancels the other's.
--

local M = {}

local OLLAMA_URL = "http://localhost:11434"
local PROBE_INTERVAL_MS = 10000

-- Ollama ignores the key, but Minuet sends nothing without one. A string would name an
-- environment variable, and none is sure to be set: not even TERM, outside a terminal.
local function ollama_key()
  return "ollama"
end

-- What the last probe found: nil until the first one has answered.
local ollama = { up = nil, probed_at = nil }

-- Ask the local server whether it is running, without blocking. Says so once when it is not.
function M.probe_ollama()
  ollama.probed_at = vim.uv.now()

  local function finish(up)
    if not up and ollama.up ~= false then
      vim.notify(
        "Minuet: Ollama is not running at " .. OLLAMA_URL .. ", so AI completion is paused",
        vim.log.levels.WARN
      )
    end
    ollama.up = up
  end

  local started = pcall(
    vim.system,
    { "curl", "-sf", "-m", "1", OLLAMA_URL .. "/api/version" },
    {},
    vim.schedule_wrap(function(result)
      finish(result.code == 0)
    end)
  )
  if not started then -- no curl
    finish(false)
  end
end

-- Minuet reports every failed request, and it sends one for each pause in typing. Automatic
-- requests to Ollama therefore wait until the server is known to be up.
local function provider_is_reachable()
  if require("minuet").config.provider ~= "openai_fim_compatible" then
    return true
  end
  if not ollama.probed_at or vim.uv.now() - ollama.probed_at > PROBE_INTERVAL_MS then
    M.probe_ollama()
  end
  return ollama.up == true
end

local SENSITIVE_NAMES = {
  "^%.env",
  "%.env$",
  "%.pem$",
  "%.key$",
  "^id_[%w_-]+$", -- SSH keys, but not a source file such as id_map.py
  "^credentials",
  "^%.netrc",
  "^%.npmrc",
}

--- Whether the text of this buffer must stay out of AI requests: a file that usually holds
--- secrets, or a buffer that is not a file.
---@param buf? integer defaults to the current buffer
function M.is_sensitive_buffer(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  if vim.bo[buf].buftype ~= "" then
    return true
  end
  local name = vim.fs.basename(vim.api.nvim_buf_get_name(buf))
  return vim.iter(SENSITIVE_NAMES):any(function(pattern)
    return name:find(pattern) ~= nil
  end)
end

function M.setup()
  require("minuet").setup({
    -- Default to local Ollama (switch to Claude with <leader>mc)
    provider = "openai_fim_compatible",
    enable_predicates = {
      function()
        return not M.is_sensitive_buffer()
      end,
      provider_is_reachable,
    },

    -- Global settings
    n_completions = 1,
    context_window = 4000,
    context_ratio = 0.75,
    throttle = 300,
    debounce = 150,
    request_timeout = 5,
    notify = "warn",
    add_single_line_entry = true,
    after_cursor_filter_length = 15,
    before_cursor_filter_length = 2,

    -- Virtual text (ghost text) — primary frontend
    virtualtext = {
      auto_trigger_ft = { "python", "cpp", "lua" },
      auto_trigger_ignore_ft = {},
      keymap = {
        -- accept is handled by custom Tab mapping below
        accept = nil,
        accept_line = "<A-a>",
        accept_n_lines = "<A-z>",
        -- prev and next are mapped below
        dismiss = "<A-e>",
      },
      show_on_completion_menu = false,
    },

    -- Frontend toggles
    blink = { enable_auto_complete = true },
    cmp = { enable_auto_complete = false },
    lsp = { enabled_ft = {} },

    -- Provider configurations
    provider_options = {
      -- Ollama FIM via OpenAI-compatible completions endpoint
      openai_fim_compatible = {
        api_key = ollama_key,
        name = "Ollama",
        end_point = OLLAMA_URL .. "/v1/completions",
        model = "qwen2.5-coder:7b",
        stream = true,
        optional = {
          max_tokens = 256,
          top_p = 0.9,
          temperature = 0.5,
          repetition_penalty = 1.1,
        },
      },
      -- Claude chat-based completion
      claude = {
        max_tokens = 256,
        model = "claude-haiku-4-5",
        stream = true,
        api_key = "ANTHROPIC_API_KEY",
        end_point = "https://api.anthropic.com/v1/messages",
      },
    },

    -- Presets for instant runtime switching
    presets = {
      ollama = {
        provider = "openai_fim_compatible",
        n_completions = 1,
        context_window = 4000,
        throttle = 300,
        debounce = 150,
        request_timeout = 5,
        provider_options = {
          openai_fim_compatible = {
            api_key = ollama_key,
            name = "Ollama",
            end_point = OLLAMA_URL .. "/v1/completions",
            model = "qwen2.5-coder:7b",
            stream = true,
            optional = {
              max_tokens = 256,
              top_p = 0.9,
              temperature = 0.5,
              repetition_penalty = 1.1,
            },
          },
        },
      },
      claude = {
        provider = "claude",
        n_completions = 3,
        context_window = 16000,
        throttle = 1500,
        debounce = 600,
        request_timeout = 4,
        provider_options = {
          claude = {
            max_tokens = 256,
            model = "claude-haiku-4-5",
            stream = true,
            api_key = "ANTHROPIC_API_KEY",
            end_point = "https://api.anthropic.com/v1/messages",
          },
        },
      },
    },
  })

  M.probe_ollama()

  -- These keys send a request when there is no suggestion yet, without asking enable_predicates.
  for key, action in pairs({ ["<A-[>"] = "prev", ["<A-]>"] = "next" }) do
    vim.keymap.set("i", key, function()
      if M.is_sensitive_buffer() then
        vim.notify("Minuet: no AI requests from this buffer", vim.log.levels.WARN)
        return
      end
      require("minuet.virtualtext").action[action]()
    end, { desc = "AI suggestion: " .. action, silent = true })
  end

  -- Smart Tab: accept ghost text if visible, otherwise normal Tab
  vim.keymap.set("i", "<Tab>", function()
    local vt = require("minuet.virtualtext")
    if vt.action.is_visible() then
      vt.action.accept()
    else
      -- Feed a real Tab to let blink.cmp or default behavior handle it
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Tab>", true, false, true), "n", false)
    end
  end, { desc = "Accept ghost text or Tab", silent = true })

  -- Since minuet loads on InsertEnter, the FileType autocmd it creates
  -- missed the current buffer (FileType already fired). Enable auto-trigger
  -- for the current buffer if its filetype matches.
  local ft = vim.bo.filetype
  local auto_ft = { "python", "cpp", "lua" }
  for _, v in ipairs(auto_ft) do
    if ft == v then
      vim.b.minuet_virtual_text_auto_trigger = true
      break
    end
  end
end

return M
