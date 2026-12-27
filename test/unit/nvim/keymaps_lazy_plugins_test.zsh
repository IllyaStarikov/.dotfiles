#!/usr/bin/env zsh
# Test: leader keys whose plugin lazy.nvim has not loaded yet
#
# Boots the whole configuration in headless Neovim with a private HOME and types the keys, once per
# case, so that each case starts with nothing loaded. The installed plugins are only read: Mason is
# replaced by a stand-in, CI=true keeps lazy.nvim from installing anything, and `curl` is a
# stand-in that fails unless a case creates the file $SERVER_UP.

export TEST_DIR="${TEST_DIR:-$(cd "$(dirname "$0")/../.." && pwd)}"
export DOTFILES_DIR="${DOTFILES_DIR:-$(cd "$TEST_DIR/.." && pwd)}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"

if ! command -v nvim >/dev/null 2>&1; then
  echo "[SKIP] nvim is not installed"
  exit 77
fi
if ! nvim_plugins_synced; then
  echo "[SKIP] the Neovim plugins are not installed"
  exit 77
fi

setup_test

plugin_data="${XDG_DATA_HOME:-$HOME/.local/share}/nvim"
sandbox="${TEST_TMP_DIR:A}/keymaps-lazy"
export HOME="$sandbox/home"
export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
export CI=true
unset NVIM NVIM_APPNAME VIMRUNTIME TMUX KITTY_LISTEN_ON MACHINE_TYPE HOSTNAME
mkdir -p "$XDG_CONFIG_HOME" "$XDG_DATA_HOME/nvim" "$XDG_STATE_HOME/nvim/lazy" "$XDG_CACHE_HOME"
ln -s "$DOTFILES_DIR/src/neovim" "$XDG_CONFIG_HOME/nvim"
# The installed plugins, with a matcher for blink.cmp that belongs to another release. blink.cmp
# would download the right one into its directory, and note in the file "version" that it did.
# lazy.nvim does not take a link for a plugin, so only the entries of each one are links.
zmodload -F zsh/files b:zf_mkdir b:zf_ln
matcher="$XDG_DATA_HOME/nvim/lazy/blink.cmp/target/release"
zf_mkdir -p "$matcher"
touch "$matcher"/libblink_cmp_fuzzy.{dylib,so}
print -n v1.0.0 >"$matcher/version"
for plugin in "$plugin_data"/lazy/*(-/); do
  zf_mkdir -p "$XDG_DATA_HOME/nvim/lazy/${plugin:t}"
  for entry in "$plugin"/*(DN); do
    [[ "$entry" == */blink.cmp/target ]] \
      || zf_ln -s "$entry" "$XDG_DATA_HOME/nvim/lazy/${plugin:t}/${entry:t}"
  done
done
[[ -d "$plugin_data/site" ]] && ln -s "$plugin_data/site" "$XDG_DATA_HOME/nvim/site"
# A fresh time of the last check keeps lazy.nvim from fetching updates.
print "{\"checker\":{\"last_check\":$(date +%s)}}" >"$XDG_STATE_HOME/nvim/lazy/state.json"
# Dotfiles without a private clone, so that this is a personal machine.
mkdir -p "$sandbox/dotfiles" "$sandbox/files" "$sandbox/bin"
ln -s "$DOTFILES_DIR/src" "$sandbox/dotfiles/src"
export SERVER_UP="$sandbox/server-up"
print '#!/bin/sh\n[ -e "$SERVER_UP" ] || exit 7' >"$sandbox/bin/curl"
chmod +x "$sandbox/bin/curl"
export PATH="$sandbox/bin:$PATH"

cat >"$sandbox/before.lua" <<'LUA'
local function nothing() end
vim.lsp.enable = nothing
-- The byte-code cache puts a file's whole path in one file name, which gets too long here.
vim.loader.enable = nothing
-- For its matcher in Lua, blink.cmp needs neither a download nor a note in its own directory.
package.preload["plugins.completion"] = function()
  local options = dofile(vim.fn.stdpath("config") .. "/plugins/completion.lua")
  options.fuzzy.implementation = "lua"
  return options
end
for name, module in pairs({
  ["mason"] = { setup = nothing },
  ["mason-lspconfig"] = { setup = nothing },
  ["mason-registry"] = {
    refresh = nothing,
    on = nothing,
    sources = { append = nothing },
    get_installed_package_names = function() return {} end,
    has_package = function() return false end,
  },
}) do
  package.preload[name] = function() return module end
end

local failures = {}

function _G.check(what, got, want)
  if not vim.deep_equal(got, want) then
    table.insert(failures, ("%s: expected %s, got %s"):format(
      what, vim.inspect(want), vim.inspect(got)))
  end
end

-- Type keys as a user would, mappings included.
function _G.feed(keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, true, true), "mtx", false)
end

-- True once the condition holds, false when it does not within five seconds.
function _G.eventually(condition)
  return (vim.wait(5000, condition, 5))
end

function _G.is_loaded(name)
  return require("lazy.core.config").plugins[name]._.loaded ~= nil
end

function _G.run_case()
  -- Here, because the configuration sets vim.notify itself.
  _G.notes = {}
  vim.notify = function(message) table.insert(_G.notes, tostring(message)) end
  local ok, err = xpcall(dofile, debug.traceback, vim.env.CASE)
  if not ok then
    table.insert(failures, err)
  end
  table.insert(failures, "done")
  vim.fn.writefile(vim.split(table.concat(failures, "\n"), "\n"), vim.env.REPORT)
  vim.cmd("qall!")
end
LUA

# Runs the Lua on stdin in the booted configuration. Fails with the checks that did not hold.
run_case() {
  export CASE="$sandbox/case.lua" REPORT="$sandbox/report"
  local errors
  rm -f "$REPORT"
  cat >"$CASE"
  errors="$(cd "$sandbox/files" && DOTFILES="$sandbox/dotfiles" timeout 90 \
    nvim --headless -i NONE --cmd "luafile $sandbox/before.lua" -c "lua run_case()" \
    2>&1 </dev/null)"
  [[ -f "$REPORT" ]] || { fail "the case did not finish: $errors"; return 1 }
  assert_equals "$(<"$REPORT")" "done" || return
  assert_equals "$(<"$matcher/version")" v1.0.0 "blink.cmp changed the installed plugin"
}

describe "Keys of plugins that load on demand"

test_symbol_keys_work_before_the_outline_was_opened() {
  local -a move
  local keys
  print -l 'local outer = {}' 'function outer.one()' '  local function inner()' \
    '    return 1' '  end' '  return inner' 'end' 'function outer.two()' '  return 2' 'end' \
    >"$sandbox/files/symbols.lua"
  # Large enough that treesitter is still at work when the key is typed.
  print -l "local function big"{1..3000}$'()\n  return { 1, 2 }\nend' >"$sandbox/files/big.lua"
  # keys, file, name the cursor starts on, line it goes to
  for keys in "<Space>cn symbols.lua outer.one 3" "<Space>cp symbols.lua outer.two 3" \
    "<Space>cN symbols.lua inner 8" "<Space>cP symbols.lua inner 2" \
    "<Space>cg symbols.lua outer.two 2" "3<Space>cg symbols.lua outer.one 8" \
    "2<Space>cn symbols.lua outer.one 8" "<Space>cn big.lua big1 4"; do
    move=(${=keys})
    run_case <<LUA || { echo "with $keys"; return 1 }
      vim.cmd("edit ${move[2]}")
      vim.fn.cursor(1, 1)
      assert(vim.fn.search([[${move[3]}(]], "c") > 0, "the starting point is missing")
      check("aerial is loaded before the key", is_loaded("aerial.nvim"), false)
      vim.v.errmsg = ""
      feed("${move[1]}")
      check("line", vim.fn.line("."), ${move[4]})
      check("error", vim.v.errmsg, "")
LUA
  done

  print 'no symbols here' >"$sandbox/files/symbols.txt"
  run_case <<'LUA'
    vim.cmd("edit symbols.txt")
    feed("<Space>cn")
    check("a file without symbols", _G.notes, { "Aerial could find no supported backend" })
LUA
}

test_minuet_keys_work_before_insert_mode() {
  run_case <<'LUA'
    vim.cmd("enew")
    check("minuet is loaded before the key", is_loaded("minuet-ai.nvim"), false)
    feed("<Space>mo")
    check("mo", _G.notes[#_G.notes], "Minuet: Ollama")
    check("mo sets the provider", require("minuet").config.provider, "openai_fim_compatible")
    feed("<Space>mc")
    check("mc", _G.notes[#_G.notes], "Minuet: Claude")
    check("mc sets the provider", require("minuet").config.provider, "claude")
    local blink = require("minuet").config.blink.enable_auto_complete
    feed("<Space>mb")
    check("mb", require("minuet").config.blink.enable_auto_complete, not blink)
    feed("<Space>mt")
    check("mt", vim.b.minuet_virtual_text_auto_trigger, true)
LUA
}

test_minuet_ollama_key_notices_a_server_that_was_started() {
  rm -f "$SERVER_UP"
  run_case <<'LUA'
    vim.cmd("edit any.lua")
    -- Whether a pause in typing would send a request.
    local function ready()
      return vim.iter(require("minuet").config.enable_predicates):all(function(allows)
        return allows()
      end)
    end
    -- With the clock stopped, no answer gets old enough to ask again.
    vim.uv.now = function() return 0 end
    feed("<Space>mo")
    check("the stopped server is reported", eventually(function()
      return table.concat(_G.notes, "\n"):find("Ollama is not running", 1, true) ~= nil
    end), true)
    check("requests while the server is down", ready(), false)

    vim.fn.writefile({}, vim.env.SERVER_UP)
    feed("<Space>mo")
    check("requests after the server was started", eventually(ready), true)
LUA
  rm -f "$SERVER_UP"
}

test_buffer_digits_follow_the_tab_line() {
  run_case <<'LUA'
    for _, name in ipairs({ "a.txt", "b.txt", "c.txt" }) do
      vim.cmd("edit " .. name)
    end
    local function current() return vim.fs.basename(vim.api.nvim_buf_get_name(0)) end
    assert(eventually(function() return vim.o.tabline ~= "" end), "bufferline did not start")
    vim.cmd("bwipeout a.txt")
    -- Evaluates the tab line, as drawing the screen does.
    vim.api.nvim_eval_statusline(vim.o.tabline, { use_tabline = true })

    feed("<Space>b1")
    check("b1 is the first tab", current(), "b.txt")
    feed("<Space>b2")
    check("b2 is the second tab", current(), "c.txt")
    feed("<Space>b1")
    feed("<Space>b9")
    check("a digit without a tab stays", current(), "b.txt")
    check("a digit without a tab says so", _G.notes[#_G.notes], "No buffer 9 in the tab line")

    -- More tabs than fit: the digit counts all of them, not those on the screen.
    vim.o.columns = 40
    for _, name in ipairs({ "d.txt", "e.txt", "f.txt", "g.txt", "h.txt" }) do
      vim.cmd("edit " .. name)
    end
    vim.api.nvim_eval_statusline(vim.o.tabline, { use_tabline = true })
    local state = require("bufferline.state")
    check("some tabs do not fit", #state.visible_components < #state.components, true)
    feed("<Space>b1")
    check("b1 in a crowded tab line", current(), "b.txt")
LUA
}

test_every_command_a_mapping_runs_exists() {
  : >"$sandbox/files/any.txt"
  local machine
  # On a work machine some plugins are turned off.
  for machine in personal acme; do
    MACHINE_TYPE="$machine" run_case <<'LUA' || { echo "on the machine type $machine"; return 1 }
      check("company", vim.g.work_profile or "personal", vim.env.MACHINE_TYPE)
      vim.cmd("edit any.txt") -- loads the plugins that wait for a file
      -- bufferline adds its commands a moment later
      eventually(function() return vim.fn.exists(":BufferLineCycleNext") == 2 end)
      local missing, ai_keys, seen = {}, 0, 0
      for _, mode in ipairs({ "n", "x" }) do
        for _, map in ipairs(vim.api.nvim_get_keymap(mode)) do
          local command = (map.rhs or ""):match("^<[Cc]md>(%u%w*)")
            or (map.rhs or ""):match("^:(%u%w*)")
          if command then
            seen = seen + 1
            if vim.fn.exists(":" .. command) ~= 2 then
              table.insert(missing, map.lhs .. " " .. command)
            end
          end
          if vim.startswith(map.lhs, " a") then
            ai_keys = ai_keys + 1
          end
        end
      end
      check("mappings that run a command were found", seen > 10, true)
      check("mappings to commands that do not exist", missing, {})
      -- Some of them call a function, so the check above does not see them.
      local codecompanion = require("lazy.core.config").plugins["codecompanion.nvim"] ~= nil
      check("AI keys exist where CodeCompanion does", ai_keys > 0, codecompanion)
LUA
  done
}

test_no_key_is_defined_twice() {
  run_case <<'LUA'
    -- The keys of the specs that are in effect, however each spec writes them
    local function id(mode, lhs)
      return mode .. " " .. vim.fn.keytrans(vim.api.nvim_replace_termcodes(lhs, true, true, true))
    end
    local in_specs, count = {}, 0
    for name, plugin in pairs(require("lazy.core.config").plugins) do
      for _, key in pairs(plugin._.handlers and plugin._.handlers.keys or {}) do
        in_specs[id(key.mode or "n", key.lhs)] = name
        count = count + 1
      end
    end
    check("keys were found in the specs", count > 50, true)

    -- Load the keymap modules once more and see what they map.
    for module in pairs(package.loaded) do
      if module == "keymaps" or vim.startswith(module, "keymaps.") then
        package.loaded[module] = nil
      end
    end
    local set, mapped, twice = vim.keymap.set, 0, {}
    vim.keymap.set = function(modes, lhs, rhs, opts)
      for _, mode in ipairs(type(modes) == "table" and modes or { modes }) do
        mapped = mapped + 1
        local owner = in_specs[id(mode, (lhs:gsub("<[Ll]eader>", "<Space>")))]
        if owner then
          table.insert(twice, mode .. " " .. lhs .. " (" .. owner .. ")")
        end
      end
      set(modes, lhs, rhs, opts)
    end
    require("keymaps")
    check("the modules were loaded again", mapped > 100, true)
    table.sort(twice)
    check("keys that a spec replaces", twice, {})
LUA
}

run_test_functions
run_tests
rc=$?
cleanup_test
exit $rc
