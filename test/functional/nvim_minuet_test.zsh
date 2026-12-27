#!/usr/bin/env zsh
# Checks plugins/minuet.lua: when typing sends completion requests, and what it
# says when the local Ollama server is not running. No request leaves the
# machine: `curl` is a stand-in that records what it was asked for.

source "${0:A:h:h}/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_embed.zsh"

nvim_embed_setup minuet-ai.nvim plenary.nvim || exit 77

# The server is up while this file exists.
export SERVER_UP="$TEST_TMP_DIR/server-up"
export REQUESTS="$TEST_TMP_DIR/requests"
export ANTHROPIC_API_KEY="test-key"
# A Neovim that was not started in a terminal has no TERM, which Minuet's documentation uses as
# the "key" for a server that needs none.
unset TERM
mkdir -p "$TEST_TMP_DIR/bin"
stand_in "$TEST_TMP_DIR/bin/curl" <<'SH'
case "$*" in
  *11434/api/version*) ;;
  *11434*) echo ollama >>"$REQUESTS" ;;
  *anthropic*) echo claude >>"$REQUESTS" ;;
esac
[ -e "$SERVER_UP" ] || exit 7
SH
export PATH="$TEST_TMP_DIR/bin:$PATH"

# Usage: run_with_server <up|down>, with the Lua to run on stdin.
run_with_server() {
  rm -f "$SERVER_UP" "$REQUESTS"
  [[ "$1" == up ]] && : >"$SERVER_UP"
  {
    cat <<'LUA'
local child = embed.start({ "plenary.nvim", "minuet-ai.nvim" })
child.lua([[
  vim.cmd.edit("a.py")

  -- Minuet asks its predicates once for each pause in typing.
  local utils = require("minuet.utils")
  local run_hooks = utils.run_hooks_until_failure
  _G.pauses = 0
  utils.run_hooks_until_failure = function(...)
    local result = run_hooks(...)
    _G.pauses = _G.pauses + 1
    return result
  end
  _G.skipped_ms = 0
  local now = vim.uv.now
  vim.uv.now = function()
    return now() + _G.skipped_ms
  end
  -- How many times the config has asked whether the server is up and got its answer.
  _G.probes = 0
  local system = vim.system
  vim.system = function(cmd, opts, on_exit)
    return system(cmd, opts, function(result)
      on_exit(result)
      if vim.endswith(cmd[#cmd], "/api/version") then
        vim.schedule(function()
          _G.probes = _G.probes + 1
        end)
      end
    end)
  end
  -- How often the config has said that the server is down.
  function _G.notices()
    return #vim.tbl_filter(function(message)
      return message:find("Ollama is not running", 1, true) ~= nil
    end, _G.messages)
  end
  function _G.requests()
    local ok, lines = pcall(vim.fn.readfile, vim.env.REQUESTS)
    return ok and table.concat(lines, " ") or ""
  end

  require("plugins.minuet").setup()
]])
-- The first start of a program can take seconds, and nothing is sent before the answer.
child.wait_for("_G.probes > 0")
child.keys("i")
child.wait_for([[vim.fn.mode() == "i"]])

local function type_and_pause()
  local pauses = child.lua("return _G.pauses")
  -- A pause right after a request is throttled and does not count: type again.
  for _ = 1, 20 do
    child.keys("ab ")
    local counted = vim.wait(1000, function()
      return child.lua("return _G.pauses") > pauses
    end, 10)
    if counted then
      return
    end
  end
  print("Minuet did not react to typing")
  os.exit(1)
end

-- Type when the last answer about the server is so old that the config asks again.
local function type_after_a_while()
  child.lua("_G.probes, _G.skipped_ms = 0, _G.skipped_ms + 60000")
  type_and_pause()
  child.wait_for("_G.probes > 0")
end

local function type_until(expr)
  for _ = 1, 20 do
    type_and_pause()
    -- A new request stops the one before it, which may not have been recorded yet.
    local done = vim.wait(2000, function()
      return child.lua("return " .. expr)
    end, 10)
    if done then
      return
    end
  end
  print("typing did not lead to: " .. expr)
end
LUA
    cat
  } | nvim_embed_run
}

test_a_stopped_server_is_reported_once() {
  local out="$(run_with_server down <<'LUA'
for _ = 1, 3 do
  type_after_a_while()
end
child.report("messages", "#_G.messages", 1)
child.report("notices", "notices()", 1)
child.report("requests", "requests()", "")
LUA
)"
  assert_equals "$out" $'messages=1\nnotices=1\nrequests='
}

test_a_running_server_gets_requests() {
  local out="$(run_with_server up <<'LUA'
type_until([[requests():find("ollama") ~= nil]])
child.report("messages", "_G.messages", {})
LUA
)"
  assert_equals "$out" "messages=[]"
}

test_a_server_started_or_stopped_later_is_noticed() {
  local out="$(run_with_server down <<'LUA'
child.report("notices while down", "notices()", 1)
vim.fn.writefile({}, os.getenv("SERVER_UP"))
type_after_a_while()
type_until([[requests():find("ollama") ~= nil]])

os.remove(os.getenv("SERVER_UP"))
child.lua([[require("plugins.minuet").probe_ollama()]])
-- A request may still be under way, and Minuet reports its failure as well.
child.report("notices after a stop", "notices()", 2)
LUA
)"
  assert_equals "$out" $'notices while down=1\nnotices after a stop=2'
}

test_claude_does_not_need_the_local_server() {
  local out="$(run_with_server down <<'LUA'
child.lua([[vim.cmd("Minuet change_preset claude")]])
type_until([[requests():find("claude") ~= nil]])
child.report("requests", [[requests():match("^claude")]], "claude")
LUA
)"
  assert_equals "$out" "requests=claude"
}

test_the_ollama_preset_sends_requests_too() {
  local out="$(run_with_server up <<'LUA'
child.lua([[vim.cmd("Minuet change_preset claude")]])
child.lua([[vim.cmd("Minuet change_preset ollama")]])
type_until([[requests():find("ollama") ~= nil]])
child.report("requests", [[requests():match("^ollama")]], "ollama")
LUA
)"
  assert_equals "$out" "requests=ollama"
}

run_test_functions
run_tests
