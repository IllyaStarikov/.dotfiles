#!/usr/bin/env zsh
# Test: which language servers src/neovim/lsp.lua turns on, and what it tells every one of them.
#
# Runs the config without plugins (see test/lib/nvim_sandbox.zsh), so it also works where they are
# not installed. functional/nvim_lsp_attach_test.zsh covers the rest of lsp.lua, together with
# nvim-lspconfig, and init_zsh_test.zsh checks that the complete config runs it.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_sandbox.zsh"

nvim_sandbox_init || exit $?
trap nvim_sandbox_cleanup EXIT

describe "Neovim language servers"

test_every_language_has_its_server() {
  nvim_sandbox_config <<'LUA'
require("lsp").setup()
local servers = {
  ["C and C++"] = "clangd",
  CMake = "cmake",
  CSS = "cssls",
  Dockerfile = "dockerls",
  Go = "gopls",
  HTML = "html",
  ["JavaScript and TypeScript"] = "ts_ls",
  JSON = "jsonls",
  LaTeX = "texlab",
  Lua = "lua_ls",
  Markdown = "marksman",
  Perl = "perlnavigator",
  Python = "pyright",
  Ruby = "solargraph",
  Rust = "rust_analyzer",
  shell = "bashls",
  Swift = vim.fn.has("mac") == 1 and "sourcekit" or nil,
  TOML = "taplo",
  XML = "lemminx",
  YAML = "yamlls",
  Zig = "zls",
}
local missing = {}
for language, server in vim.spairs(servers) do
  if not vim.lsp.is_enabled(server) then
    table.insert(missing, ("%s (%s)"):format(language, server))
  end
end
assert(#missing == 0, "languages without a server: " .. table.concat(missing, ", "))
LUA
}

# Starts a server with the resolved settings of lua_ls that runs inside Neovim. It never answers
# the shutdown request, and creates the file "terminated" when it is stopped anyway.
cat >"$NVIM_SANDBOX/server.lua" <<'LUA'
require("lsp").setup()
local server = {}
local stopped = false
vim.lsp.start(vim.tbl_extend("force", vim.lsp.config.lua_ls, {
  cmd = function()
    return {
      request = function(method, params, callback)
        if method == "initialize" then
          server.capabilities = params.capabilities
          vim.schedule(function()
            callback(nil, { capabilities = vim.empty_dict() })
          end)
        end
        return true, 1
      end,
      notify = function()
        return true
      end,
      is_closing = function()
        return stopped
      end,
      terminate = function()
        stopped = true
        vim.fn.writefile({}, "terminated")
      end,
    }
  end,
}))
local function is_running()
  local client = vim.lsp.get_clients({ name = "lua_ls" })[1]
  return client and client.initialized
end
assert(vim.wait(10000, is_running, 10), "the server did not start")
return server
LUA

# macOS runs out of file handles when servers have Neovim watch whole projects.
test_servers_do_not_ask_neovim_to_watch_files() {
  nvim_sandbox_config <<'LUA'
local server = dofile(vim.env.NVIM_SANDBOX .. "/server.lua")
local watching = server.capabilities.workspace.didChangeWatchedFiles
assert(watching.dynamicRegistration == false, vim.inspect(watching))
LUA
}

# By default Neovim quits and leaves such a server running.
test_a_server_that_ignores_the_shutdown_request_is_stopped() {
  rm -f "$NVIM_SANDBOX/work/terminated"
  nvim_sandbox_config <<'LUA' || return 1
dofile(vim.env.NVIM_SANDBOX .. "/server.lua")
LUA
  assert_file_exists "$NVIM_SANDBOX/work/terminated" "Neovim did not stop the server"
}

run_test_functions
run_tests
