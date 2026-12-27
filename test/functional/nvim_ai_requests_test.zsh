#!/usr/bin/env zsh
# Checks which AI requests plugins/minuet.lua and plugins/completion.lua send together: the
# ghost text and the completion menu are two frontends of one plugin. No request leaves the
# machine: `curl` is a stand-in that records what it was asked for.

export TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_embed.zsh"

nvim_embed_setup blink.cmp LuaSnip minuet-ai.nvim plenary.nvim lazy.nvim || exit 77

export REQUESTS="$TEST_TMP_DIR/requests"
export ANTHROPIC_API_KEY="test-key"
mkdir -p "$TEST_TMP_DIR/bin"
# Logs "sent" (or "leaked", when the text of a secret file is in the request), then "killed" or
# "done". It takes long enough for a second request to find the first one still running.
cat >"$TEST_TMP_DIR/bin/curl" <<'SH'
#!/bin/sh
case "$*" in *api/version*) exit 0 ;; esac
trap 'echo killed >>"$REQUESTS"; exit 1' TERM INT HUP
event=sent
for argument in "$@"; do
  case "$argument" in
    @*) grep -q TOP_SECRET "${argument#@}" && event=leaked ;;
    *TOP_SECRET*) event=leaked ;;
  esac
done
echo "$event" >>"$REQUESTS"
sleep "${REQUEST_SECONDS:-0}" &
wait
echo done >>"$REQUESTS"
SH
chmod +x "$TEST_TMP_DIR/bin/curl"
export PATH="$TEST_TMP_DIR/bin:$PATH"

# Usage: run, with Lua on stdin. The child has the menu and the ghost text set up.
run() {
  rm -f "$REQUESTS"
  {
    cat <<'LUA'
local child = embed.start({ "plenary.nvim", "LuaSnip", "blink.cmp", "minuet-ai.nvim" })
child.lua([[
  -- What completion.lua reads of lazy.nvim, which is not loaded here.
  package.loaded["lazy.core.config"] = {
    plugins = { ["minuet-ai.nvim"] = { _ = { installed = true } } },
  }
  -- The installed matcher is used as it is: a test must not download one.
  local no_download = { fuzzy = { prebuilt_binaries = { download = false } } }
  require("blink.cmp").setup(
    vim.tbl_deep_extend("force", require("plugins.completion"), no_download)
  )
  require("plugins.minuet").setup()
  -- Later results of the check are not needed: the stand-in is always up.
  _G.reachable = require("minuet").config.enable_predicates[2]
  -- Counted here because a request that is cancelled at once never reaches the log.
  _G.started = 0
  local system = vim.system
  vim.system = function(command, ...)
    if table.concat(command, " "):find("/v1/", 1, true) then
      _G.started = _G.started + 1
    end
    return system(command, ...)
  end
  function _G.requests()
    local ok, lines = pcall(vim.fn.readfile, vim.env.REQUESTS)
    return ok and table.concat(lines, " ") or ""
  end
]])
child.wait_for([[package.loaded["blink.cmp.completion"] ~= nil]])
child.wait_for("reachable()")

local function edit(filename, line)
  child.lua([[vim.cmd("stopinsert") vim.cmd.edit({ (...), bang = true })]], filename)
  child.lua([[vim.api.nvim_set_current_line(...)]], line or "")
  child.keys("A")
  child.wait_for([[vim.fn.mode() == "i"]])
end
LUA
    cat
    print -r -- "child.stop()"
  } | nvim_embed_run
}

test_one_burst_of_typing_sends_one_request() {
  local out="$(REQUEST_SECONDS=0.5 run <<'LUA'
-- Entering insert mode asks as well.
edit("a.py")
child.wait_for([[requests():find("done")]])
vim.fn.delete(vim.env.REQUESTS)
child.lua("_G.started = 0")
child.keys("x = foo")
child.wait_for([[requests():find("done")]])
child.report("started", "_G.started", 1)
child.report("log", "requests()", "sent done")
LUA
)"
  assert_equals "$out" $'started=1\nlog=sent done'
}

test_the_menu_asks_where_there_is_no_ghost_text() {
  local out="$(run <<'LUA'
edit("a.sh")
child.keys("x = foo")
child.report("shell", [[requests():find("sent") ~= nil]], true)
vim.fn.delete(vim.env.REQUESTS)
edit("a.py")
child.lua([[vim.cmd("Minuet virtualtext disable")]])
child.wait_for([[not requests():find("sent") or vim.fn.delete(vim.env.REQUESTS)]])
child.keys("x = foo")
child.report("python, ghost text off", [[requests():find("sent") ~= nil]], true)
LUA
)"
  assert_equals "$out" $'shell=true\npython, ghost text off=true'
}

test_text_of_a_secret_file_is_never_sent() {
  local out="$(run <<'LUA'
child.lua([[
  vim.cmd("Minuet change_preset claude")
  local config = require("minuet").config
  config.debounce, config.throttle = 10, 0
]])
-- "ghost" is a word like "bc", typed with ghost text on.
for _, name in ipairs({ ".env.zsh", "plain.zsh" }) do
  for _, keys in ipairs({ "bc", "<C-Space>", "<A-]>", "<A-[>", "ghost" }) do
    vim.fn.delete(vim.env.REQUESTS)
    edit(name, "export KEY=TOP_SECRET x")
    child.lua("vim.b.minuet_virtual_text_auto_trigger = ...", keys == "ghost")
    child.keys(keys)
    -- Nothing announces a request that is not made, so give it a moment.
    local leaked = vim.wait(name == "plain.zsh" and 5000 or 400, function()
      return child.lua([[return requests():find("leaked") ~= nil]])
    end, 10)
    print(name .. " " .. keys .. " " .. tostring(leaked))
  end
end
LUA
)"
  assert_equals "$out" ".env.zsh bc false
.env.zsh <C-Space> false
.env.zsh <A-]> false
.env.zsh <A-[> false
.env.zsh ghost false
plain.zsh bc true
plain.zsh <C-Space> true
plain.zsh <A-]> true
plain.zsh <A-[> true
plain.zsh ghost true"
}

test_secret_files_are_recognised_by_name() {
  local out="$(run <<'LUA'
child.lua([[
  local sensitive = require("plugins.minuet").is_sensitive_buffer
  local names = {
    ".env", ".env.zsh", ".env.local", "prod.env", "server.pem", "server.key",
    "id_ed25519", "id_rsa_work", "credentials", "credentials.json", ".netrc", ".npmrc",
    "a.py", "id_map.py", "environment.md", "keys.lua", "env.lua",
  }
  _G.secret, _G.plain = {}, {}
  for _, name in ipairs(names) do
    local buf = vim.fn.bufadd("/x/.env/" .. name)
    table.insert(sensitive(buf) and _G.secret or _G.plain, name)
  end
  _G.scratch = sensitive(vim.api.nvim_create_buf(false, true))
]])
print(table.concat(child.lua("return _G.secret"), " "))
print(table.concat(child.lua("return _G.plain"), " "))
child.report("not a file", "_G.scratch", true)
LUA
)"
  assert_equals "$out" ".env .env.zsh .env.local prod.env server.pem server.key \
id_ed25519 id_rsa_work credentials credentials.json .netrc .npmrc
a.py id_map.py environment.md keys.lua env.lua
not a file=true"
}

# Usage: menu_sources <the fields of Minuet's plugin spec that matter, as Lua>. Starts blink.cmp
# through lazy.nvim, enters insert mode and prints the sources of the completion menu.
menu_sources() {
  {
    print -r -- "local minuet = { $1 }"
    cat <<'LUA'
local child = embed.start({})
child.lua([[
  local minuet = ...
  local installed = vim.env.NVIM_TEST_DATA .. "/lazy/"
  vim.opt.runtimepath:prepend(installed .. "lazy.nvim")
  vim.go.loadplugins = true -- off with -u NONE, and lazy.nvim does nothing without it
  minuet[1] = "milanglacier/minuet-ai.nvim"
  minuet.dir = minuet.dir or installed .. "minuet-ai.nvim"
  minuet.config = function()
    require("plugins.minuet").setup()
  end
  require("lazy").setup({
    spec = {
      {
        "saghen/blink.cmp",
        dir = installed .. "blink.cmp",
        opts = function()
          local no_download = { fuzzy = { prebuilt_binaries = { download = false } } }
          return vim.tbl_deep_extend("force", require("plugins.completion"), no_download)
        end,
      },
      { "L3MON4D3/LuaSnip", dir = installed .. "LuaSnip" },
      { "nvim-lua/plenary.nvim", dir = installed .. "plenary.nvim" },
      minuet,
    },
    install = { missing = false },
    change_detection = { enabled = false },
    pkg = { enabled = false },
    rocks = { enabled = false },
    performance = { rtp = { reset = false } },
  })
]], minuet)
child.wait_for([[package.loaded["blink.cmp.completion"] ~= nil]])
child.keys("ix")
child.wait_for([[_G.text() == "x"]])
print(child.lua([[return table.concat(require("blink.cmp.config").sources.default, " ")]]))
print("error: " .. child.lua("return vim.v.errmsg"))
child.stop()
LUA
  } | nvim_embed_run
}

test_the_menu_has_ai_only_when_minuet_is_in_use() {
  local plain=$'lsp path snippets buffer\nerror: '
  assert_equals "$(menu_sources "")" $'lsp path snippets buffer minuet\nerror: ' "in use" &&
    assert_equals "$(menu_sources "enabled = false")" "$plain" "installed but disabled" &&
    assert_equals "$(menu_sources "dir = '/nonexistent/minuet-ai.nvim'")" "$plain" "not installed"
}

run_test_functions
run_tests
