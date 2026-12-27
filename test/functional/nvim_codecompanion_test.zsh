#!/usr/bin/env zsh
# Checks what CodeCompanion makes of plugins/ai.lua (adapters, model and prompt), and starting
# the MLX server. `curl` and `mlx_lm.server` are stand-ins: nothing is loaded or requested.

export TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_embed.zsh"

nvim_embed_setup codecompanion.nvim plenary.nvim nvim-treesitter || exit 77

# The stand-in server appends its arguments to starts, answers while the file up exists, and
# exits with the status in the file exit once that exists.
export MLX_DIR="$TEST_TMP_DIR/mlx"
mkdir -p "$MLX_DIR/curl" "$MLX_DIR/server"
cat >"$MLX_DIR/curl/curl" <<'SH'
#!/bin/sh
case "$*" in *localhost:8080/health*) ;; *) exit 3 ;; esac
[ -e "$MLX_DIR/up" ] || exit 7
echo '{"status": "ok"}'
SH
cat >"$MLX_DIR/server/mlx_lm.server" <<'SH'
#!/bin/sh
echo "$*" >>"$MLX_DIR/starts"
polls=0
while [ ! -s "$MLX_DIR/exit" ] && [ "$polls" -lt 1000 ]; do
  sleep 0.02
  polls=$((polls + 1))
done
exit "$(cat "$MLX_DIR/exit")"
SH
chmod +x "$MLX_DIR/curl/curl" "$MLX_DIR/server/mlx_lm.server"
export PATH="$MLX_DIR/curl:$MLX_DIR/server:$PATH"

# Usage: run_on <mac|linux>. Runs the Lua on stdin with the config loaded as on
# that system. In it, state() is "adapter of each interaction / model".
run_on() {
  {
    print -r -- "local is_mac = '$1' == 'mac'"
    cat <<'LUA'
local child = embed.start({ "nvim-treesitter", "plenary.nvim", "codecompanion.nvim" })
child.lua([[
  local is_mac, has = ..., vim.fn.has
  vim.fn.has = function(feature)
    if feature == "mac" or feature == "macunix" then
      return is_mac and 1 or 0
    end
    return has(feature)
  end
  _G.ai = require("plugins.ai")
  ai.setup()

  function _G.state()
    local config = require("codecompanion.config")
    local adapters = {}
    for _, name in ipairs({ "chat", "inline", "cmd", "background" }) do
      table.insert(adapters, config.interactions[name].adapter)
    end
    local adapter = require("codecompanion.adapters").resolve(config.interactions.chat.adapter)
    return table.concat(adapters, " ") .. " / " .. adapter.schema.model.default
  end
]], is_mac)
LUA
    cat
  } | nvim_embed_run
}

readonly MLX_MODEL="mlx-community/Meta-Llama-3.1-8B-Instruct-4bit"

test_every_interaction_uses_the_local_adapter() {
  assert_equals "$(run_on mac <<<'print(child.lua("return state()"))')" \
    "mlx mlx mlx mlx / $MLX_MODEL" &&
    assert_equals "$(run_on linux <<<'print(child.lua("return state()"))')" \
      "ollama ollama ollama ollama / llama3.2:latest"
}

test_chat_uses_the_configured_system_prompt() {
  local out="$(run_on mac <<'LUA'
print(child.lua([[
  local prompt = require("codecompanion.config").interactions.chat.opts.system_prompt
  return type(prompt) == "function" and prompt({ default_system_prompt = "" }) or prompt
]]))
LUA
)"
  assert_contains "$out" "Be concise and direct"
}

test_a_model_switches_to_the_adapter_that_serves_it() {
  local out="$(run_on mac <<'LUA'
for _, model in ipairs({ "llama3.2:latest", "mlx-community/Phi-3.5-mini-instruct-4bit" }) do
  child.lua("ai.switch_model(...)", model)
  print(child.lua("return state() .. ' / ' .. vim.g.codecompanion_adapter"))
  print(child.lua("return _G.messages[#_G.messages]"))
end
LUA
)"
  assert_equals "$out" "ollama ollama ollama ollama / llama3.2:latest / ollama
CodeCompanion switched to: llama3.2:latest (ollama)
mlx mlx mlx mlx / mlx-community/Phi-3.5-mini-instruct-4bit / mlx
CodeCompanion switched to: mlx-community/Phi-3.5-mini-instruct-4bit (mlx)"
}

test_linux_always_switches_to_ollama() {
  local out="$(run_on linux <<'LUA'
child.lua("ai.switch_model(...)", "llama3.1:8b")
print(child.lua("return state()"))
LUA
)"
  assert_equals "$out" "ollama ollama ollama ollama / llama3.1:8b"
}

# Usage: run_mlx, with Lua on stdin. In it, tell(file, text) steers the stand-ins, and
# expect(text) waits until the messages, joined by "|", are `text`.
run_mlx() {
  rm -f "$MLX_DIR"/{up,exit,starts}
  {
    cat <<'LUA'
local function tell(file, text)
  vim.fn.writefile({ text or "" }, os.getenv("MLX_DIR") .. "/" .. file)
end
local function expect(text)
  child.report("messages", [[table.concat(_G.messages, "|")]], text)
end
LUA
    cat
  } | run_on mac
}

test_mlx_server_is_ready_when_it_answers() {
  local out="$(run_mlx <<'LUA'
child.lua("ai.start_mlx_server()")
child.wait_for([[vim.uv.fs_stat(vim.env.MLX_DIR .. "/starts") ~= nil]])
expect("Starting MLX server...")
tell("up")
expect("Starting MLX server...|MLX server is ready")
tell("exit", "0")
expect("Starting MLX server...|MLX server is ready|MLX server stopped (exit code 0)")
LUA
)"
  assert_equals "$out" "messages=Starting MLX server...
messages=Starting MLX server...|MLX server is ready
messages=Starting MLX server...|MLX server is ready|MLX server stopped (exit code 0)" &&
    assert_equals "$(<"$MLX_DIR/starts")" "--model $MLX_MODEL"
}

test_mlx_server_that_fails_is_never_ready() {
  local out="$(run_mlx <<'LUA'
tell("exit", "3")
child.lua("ai.start_mlx_server()")
expect("Starting MLX server...|MLX server stopped (exit code 3)")
LUA
)"
  assert_equals "$out" "messages=Starting MLX server...|MLX server stopped (exit code 3)"
}

test_mlx_server_is_started_once() {
  local out="$(run_mlx <<'LUA'
child.lua("ai.start_mlx_server()")
child.wait_for([[vim.uv.fs_stat(vim.env.MLX_DIR .. "/starts") ~= nil]])
child.lua("ai.start_mlx_server()")
expect("Starting MLX server...|MLX server is still starting")
tell("up")
expect("Starting MLX server...|MLX server is still starting|MLX server is ready")
child.lua("_G.messages = {} ai.start_mlx_server()")
expect("MLX server is already running")
tell("exit", "0")
expect("MLX server is already running|MLX server stopped (exit code 0)")
LUA
)"
  assert_equals "${out##*$'\n'}" \
    "messages=MLX server is already running|MLX server stopped (exit code 0)" &&
    assert_equals "$(<"$MLX_DIR/starts")" "--model $MLX_MODEL"
}

test_a_missing_mlx_server_is_reported() {
  local out="$(run_mlx <<'LUA'
child.lua([[vim.env.PATH = vim.env.MLX_DIR .. "/curl" ai.start_mlx_server()]])
expect("mlx_lm.server is not installed (pip install mlx-lm)")
LUA
)"
  assert_equals "$out" "messages=mlx_lm.server is not installed (pip install mlx-lm)"
}

run_test_functions
run_tests
