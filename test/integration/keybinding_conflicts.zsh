#!/usr/bin/env zsh
# Finds keys that are bound twice in one place: of two bindings for the same key, the one
# that is set first never works, and nothing says so.
#
# - Neovim runs the real config and records who maps each key. Its own list of mappings
#   cannot show a duplicate, because a later mapping replaces the earlier one.
# - tmux.conf and the zsh files are read as text, for the same reason.
#
# Each check also runs on a small config with known duplicates, to show that it finds them.

TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_full.zsh" # for link_nvim_plugins

SANDBOX="${TEST_TMP_DIR:A}/keybindings"
PLUGIN_DATA="${XDG_DATA_HOME:-$HOME/.local/share}/nvim"
PLUGINS="$SANDBOX/home/.local/share/nvim/lazy"
# The matcher in this copy belongs to another release. blink.cmp would download the right one,
# and note in the file version that it did.
MATCHER="$PLUGINS/blink.cmp/target/release"

# --- Keys found in text files -----------------------------------------------

typeset -A SEEN          # key -> the contexts it was bound in, separated by "|"
typeset -a DUPLICATES    # keys that were bound twice
typeset -i BINDING_COUNT # bindings read, duplicates included

# Usage: record_binding <key> <context>
record_binding() {
  local earlier
  (( ++BINDING_COUNT ))
  if (( ${+SEEN[$1]} )); then
    for earlier in "${(@s:|:)SEEN[$1]}"; do
      exclude_each_other "$earlier" "$2" && continue
      DUPLICATES+=("$1")
      break
    done
    SEEN[$1]+="|$2"
  else
    SEEN[$1]="$2"
  fi
}

# A context lists the branches of conditions around a binding, such as "1a 2b" for the
# first branch of condition 1 and the second branch of condition 2. Two contexts exclude
# each other when they need different branches of one condition.
exclude_each_other() {
  local first second
  for first in ${=1}; do
    for second in ${=2}; do
      [[ "${first%?}" == "${second%?}" && "$first" != "$second" ]] && return 0
    done
  done
  return 1
}

reset_bindings() {
  SEEN=()
  DUPLICATES=()
  BINDING_COUNT=0
}

# --- tmux -------------------------------------------------------------------

typeset -i CONDITION_COUNT

# Record the bindings in tmux configuration text. Usage: read_tmux <text> <context>
read_tmux() {
  local line word
  local -a command
  for line in "${(@f)1//\\$'\n'/ }"; do
    command=()
    for word in "${(@Z:C:)line}" ';'; do
      if [[ "$word" == ';' ]]; then
        read_tmux_command "$2" "${command[@]}"
        command=()
      else
        command+=("${(Q)word}")
      fi
    done
  done
}

# Usage: read_tmux_command <context> <word>...
read_tmux_command() {
  local context="$1" name="${2:-}" table=prefix branch
  shift $(( $# < 2 ? $# : 2 ))
  case "$name" in
    bind | bind-key)
      while [[ "$1" == -?* ]]; do
        case "$1" in
          -n) table=root ;;
          -*T) table="$2"; shift ;;
          -*N) shift ;;
        esac
        shift
      done
      record_binding "$table $1" "$context"
      ;;
    if | if-shell)
      while [[ "$1" == -?* ]]; do
        [[ "$1" == -*t ]] && shift
        shift
      done
      (( ++CONDITION_COUNT ))
      local condition=$CONDITION_COUNT # nested conditions advance the counter
      shift
      for branch in a b; do
        (( $# )) || break
        read_tmux "$1" "$context ${condition}$branch"
        shift
      done
      ;;
  esac
}

test_tmux_check_finds_a_duplicate() {
  reset_bindings
  read_tmux "$(cat <<'CONF'
bind -r H resize-pane -L 5
bind H select-layout tiled \; display "bind x"   # the duplicate
bind v split-window
bind-key -T copy-mode-vi v send -X begin-selection
bind -n v display root
if-shell "uname | grep -q Darwin" \
  "bind y run 'pbcopy'; \
   bind Enter run 'pbcopy'" \
  "bind y run 'xclip'"
bind -N 'a note' Enter display hello
CONF
)" ""
  assert_equals "$BINDING_COUNT" 9
  assert_equals "${(j:, :)DUPLICATES}" "prefix H, prefix Enter"
}

test_tmux_keys_are_bound_once() {
  reset_bindings
  local config="$DOTFILES_DIR/src/tmux.conf"
  read_tmux "$(<"$config")" ""
  # Every bind command in the file was understood, also in a form this parser lacks.
  assert_equals "$BINDING_COUNT" \
    "$(grep -v '^[[:space:]]*#' "$config" | grep -oE '(^|[;"{])[[:space:]]*bind(-key)? ' \
      | wc -l | tr -d ' ')" "bindings read"
  assert_greater_than "$BINDING_COUNT" 0
  assert_empty "${(j:, :)DUPLICATES}" "bound twice in tmux.conf"
}

# --- zsh --------------------------------------------------------------------

# Record the bindkey commands in zsh code. Usage: read_zsh <text>
read_zsh() {
  local line word
  local -a command
  for line in "${(@f)1}"; do
    [[ "$line" == *bindkey* ]] || continue
    command=()
    for word in "${(@Z:C:)line}" ';'; do
      if [[ "$word" == (';'|'&&'|'||'|'|'|'{'|'}'|then|else|do) ]]; then
        [[ "${command[1]:-}" == bindkey ]] && read_bindkey "${(@)command[2,-1]}"
        command=()
      else
        command+=("${(Q)word}")
      fi
    done
  done
}

# Usage: read_bindkey <argument>...
read_bindkey() {
  local keymap=viins key # zshrc selects vi mode, so "main" is viins
  while [[ "${1:-}" == -?* ]]; do
    case "$1" in
      -M) keymap="${2/#%main/viins}"; shift ;;
      -a) keymap=vicmd ;;
      -s | -R) ;;
      *) return ;; # selects or lists keymaps
    esac
    shift
  done
  while (( $# >= 2 )); do
    key="${(g:ce:)1}" # '\e.' and '^[.' are the same key
    record_binding "$keymap ${(V)key}" ""
    shift 2
  done
}

test_zsh_check_finds_a_duplicate() {
  reset_bindings
  read_zsh "$(cat <<'CONF'
bindkey -v
bindkey '^A' beginning-of-line
bindkey -M vicmd '^A' beginning-of-line
[[ -n "$EXTRA" ]] && bindkey -M viins '^A' kill-line  # the first duplicate
bindkey -M viins '\e.' insert-last-word
bindkey '^[.' kill-word
# bindkey -M vicmd '^A' kill-line
CONF
)"
  assert_equals "$BINDING_COUNT" 5
  assert_equals "${(j:, :)DUPLICATES}" "viins ^A, viins ^[."
}

test_zsh_keys_are_bound_once() {
  reset_bindings
  local file
  for file in "$DOTFILES_DIR"/src/zsh/{zshrc,*.zsh}; do
    read_zsh "$(<"$file")"
  done
  assert_greater_than "$BINDING_COUNT" 0
  assert_empty "${(j:, :)DUPLICATES}" "bound twice in src/zsh"
}

# --- Neovim -----------------------------------------------------------------

# Create the home directory in which Neovim runs. Returns 1 when that fails.
# Usage: prepare_nvim <config directory>
prepare_nvim() {
  local home="$SANDBOX/home"
  rm -rf "$SANDBOX"
  mkdir -p "$home"/{.config,.cache} "$home/.local/share/nvim" "$home/.local/state/nvim/lazy" \
    "$SANDBOX/dotfiles" "$SANDBOX/files"
  ln -s "$1" "$home/.config/nvim"
  # The dotfiles without the private clone, which adds mappings on a work machine.
  ln -s "$DOTFILES_DIR/src" "$SANDBOX/dotfiles/src"
  link_nvim_plugins "$PLUGIN_DATA/lazy" "$PLUGINS" || return 1
  [[ -d "$PLUGIN_DATA/site" ]] && ln -s "$PLUGIN_DATA/site" "$home/.local/share/nvim/site"
  # A fresh time of the last check keeps lazy.nvim from fetching updates.
  print "{\"checker\":{\"last_check\":$(date +%s)}}" >"$home/.local/state/nvim/lazy/state.json"
  touch "$SANDBOX"/files/{code.py,note.md,paper.tex}

  # Runs before the config.
  cat >"$SANDBOX/record.lua" <<'LUA'
local config = vim.uv.fs_realpath(vim.fn.stdpath("config"))
local mode_groups = {
  [""] = { "n", "x", "s", "o" },
  v = { "x", "s" },
  ["!"] = { "i", "c" },
}

local record = { owners = {}, files = {} }
_G.keymap_record = record

-- One spelling for each key. Neovim maps <C-i>, <C-m> and <C-[> apart from <Tab>, <CR> and
-- <Esc>, but keytrans() does not, so those three go through it as plain text.
local function key_name(lhs)
  lhs = lhs:gsub("<[Cc]%-([IiMm%[])>", function(key)
    return "<lt>C-" .. key:upper() .. ">"
  end)
  local name = vim.fn.keytrans(vim.api.nvim_replace_termcodes(lhs, true, true, true))
  return (name:gsub("<lt>(C%-[IM%[]>)", "<%1"))
end

-- `owner` says where the mapping is made. The same place may run twice.
function record.add(modes, lhs, owner)
  local name = key_name(lhs)
  for _, group in ipairs(type(modes) == "table" and modes or { modes }) do
    for _, mode in ipairs(mode_groups[group] or { group }) do
      local id = mode .. " " .. name
      record.owners[id] = record.owners[id] or {}
      if not vim.list_contains(record.owners[id], owner) then
        table.insert(record.owners[id], owner)
      end
    end
  end
end

-- Only calls made by the config itself count. Plugins and lazy.nvim, which first maps a key to
-- a function that loads the plugin and then maps it again, are not in its directory.
local set = vim.keymap.set
---@diagnostic disable-next-line: duplicate-set-field
vim.keymap.set = function(modes, lhs, rhs, opts)
  local caller = debug.getinfo(2, "Sl")
  local path = vim.uv.fs_realpath(caller.source:sub(2)) or ""
  local buffer = opts and (opts.buffer or opts.buf)
  if not buffer and vim.startswith(path, config .. "/") then
    local file = path:sub(#config + 2)
    record.files[file] = true
    record.add(modes, lhs, file .. ":" .. caller.currentline)
  end
  return set(modes, lhs, rhs, opts)
end

-- Nothing here needs a language server.
local function nothing() end
vim.lsp.enable = nothing
-- The byte-code cache puts a file's whole path in one file name, which gets too long here.
vim.loader.enable = nothing
dofile(vim.env.TEST_DIR .. "/lib/nvim_offline.lua").setup()
LUA

  # Runs after the config. Writes one line per finding to the file $REPORT.
  cat >"$SANDBOX/report.lua" <<'LUA'
local record = _G.keymap_record
local report = {}

-- Plugins whose spec names keys without an action. Such a key only loads the plugin, and the
-- file given here maps it then.
local mapped_by = { LuaSnip = "plugins/snippets.lua" }

local function add_plugin_keys(plugins)
  local values = require("lazy.core.plugin").values
  for name, plugin in pairs(plugins) do
    for index, key in ipairs(values(plugin, "keys", true)) do
      key = type(key) == "string" and { key } or key
      local owner = ("the spec of %s, key %d"):format(name, index)
      if key[2] == nil and mapped_by[name] then
        local id = "n " .. vim.fn.keytrans(vim.api.nvim_replace_termcodes(key[1], true, true, true))
        local modes = type(key.mode) == "table" and key.mode or { key.mode or "n" }
        id = modes[1] .. id:sub(2)
        local mapped = vim.iter(record.owners[id] or {}):any(function(other)
          return vim.startswith(other, mapped_by[name] .. ":")
        end)
        if not mapped then
          table.insert(report, ("%s: %s is not mapped"):format(owner, key[1]))
        end
      elseif key[2] ~= false and key[2] ~= vim.NIL and not key.ft then
        record.add(key.mode or "n", key[1], owner)
      end
    end
  end
end

local function inspect()
  vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" })
  for file in vim.fs.dir(".") do
    vim.cmd.edit(file) -- mappings that a FileType autocommand makes
  end

  local has_lazy, lazy = pcall(require, "lazy.core.config")
  if has_lazy then
    -- These map keys only once they are loaded, which happens on the first insert.
    for _, name in ipairs({ "LuaSnip", "minuet-ai.nvim" }) do
      if lazy.plugins[name] then
        require("lazy").load({ plugins = { name } })
      end
    end
    add_plugin_keys(lazy.plugins)
  end

  for id, owners in vim.spairs(record.owners) do
    if #owners > 1 then
      table.sort(owners)
      table.insert(report, ("%s: %s"):format(id, table.concat(owners, " and ")))
    end
  end
  vim.fn.writefile(vim.fn.sort(vim.tbl_keys(record.files)), vim.env.REPORT .. ".files")
end

local ok, err = xpcall(inspect, debug.traceback)
table.insert(report, ok and "done" or err)
vim.fn.writefile(vim.split(table.concat(report, "\n"), "\n"), vim.env.REPORT)
vim.cmd("qall!")
LUA
}

# Set NVIM_REPORT to the duplicates of a config, one per line, and then "done". Set
# NVIM_FILES to the files that made a mapping.
# Usage: check_nvim <config directory>
check_nvim() {
  local home="$SANDBOX/home" output
  prepare_nvim "$1" || { NVIM_REPORT="The sandbox was not made"; return 1; }
  output="$(
    cd "$SANDBOX/files" || exit 1
    unset NVIM NVIM_APPNAME NVIM_DEBUG NVIM_DEBUG_WORK VIMRUNTIME TMUX KITTY_LISTEN_ON
    # CI=true keeps lazy.nvim from installing anything.
    HOME="$home" XDG_CONFIG_HOME="$home/.config" XDG_CACHE_HOME="$home/.cache" \
      XDG_DATA_HOME="$home/.local/share" XDG_STATE_HOME="$home/.local/state" \
      DOTFILES="$SANDBOX/dotfiles" REPORT="$SANDBOX/report" CI=true GIT_CONFIG_NOSYSTEM=1 \
      timeout 90 nvim --headless -i NONE --cmd "luafile $SANDBOX/record.lua" \
      -c "luafile $SANDBOX/report.lua" 2>&1 </dev/null
  )"
  NVIM_REPORT="Neovim wrote no report: $output"
  NVIM_FILES=""
  [[ -f "$SANDBOX/report" ]] && NVIM_REPORT="$(<"$SANDBOX/report")"
  [[ -f "$SANDBOX/report.files" ]] && NVIM_FILES="$(<"$SANDBOX/report.files")"
  return 0
}

test_nvim_check_finds_a_duplicate() {
  if ! command -v nvim >/dev/null 2>&1; then
    skip "nvim is not installed"
    return
  fi
  local config="${TEST_TMP_DIR:A}/fixture-nvim"
  rm -rf "$config"
  mkdir -p "$config"
  cat >"$config/init.lua" <<'LUA'
vim.g.mapleader = " "
local map = vim.keymap.set
map("n", "<leader>a", "1")
map({ "n", "x" }, "<F5>", "2")
map("v", "<F5>", "3") -- the first duplicate, in Visual mode only
map("n", "<F5>", "4", { buffer = true }) -- not a duplicate: a buffer may have its own
map("n", "<Tab>", "6")
map("n", "<C-i>", "7") -- not a duplicate: Neovim tells the two apart
vim.api.nvim_create_autocmd("FileType", {
  pattern = "python",
  callback = function()
    map("n", "<Space>a", "5") -- the second duplicate, once a Python file is open
  end,
})
LUA
  check_nvim "$config"
  assert_equals "$NVIM_REPORT" \
    $'n <Space>a: init.lua:12 and init.lua:3\nx <F5>: init.lua:4 and init.lua:5\ndone'
}

test_nvim_check_finds_a_key_of_a_plugin_spec() {
  if ! command -v nvim >/dev/null 2>&1 || [[ ! -d "$PLUGIN_DATA/lazy/lazy.nvim" ]]; then
    skip "nvim or lazy.nvim is not installed"
    return
  fi
  local config="${TEST_TMP_DIR:A}/fixture-lazy"
  rm -rf "$config"
  mkdir -p "$config/fixture"
  cat >"$config/init.lua" <<'LUA'
vim.g.mapleader = " "
vim.opt.runtimepath:prepend(vim.fn.stdpath("data") .. "/lazy/lazy.nvim")
vim.keymap.set("n", "<leader>a", "1")
require("lazy").setup({
  {
    name = "fixture",
    dir = vim.fn.stdpath("config") .. "/fixture",
    keys = { { "<leader>a", "2" }, { "<leader>b", "3" }, { "<leader>c", false } },
  },
}, { lockfile = vim.fn.stdpath("state") .. "/lock.json" })
LUA
  check_nvim "$config"
  assert_equals "$NVIM_REPORT" \
    $'n <Space>a: init.lua:3 and the spec of fixture, key 1\ndone'
}

test_nvim_keys_are_mapped_once() {
  if ! command -v nvim >/dev/null 2>&1 || ! nvim_plugins_synced; then
    skip "nvim or its plugins are not installed"
    return
  fi
  local file
  check_nvim "$DOTFILES_DIR/src/neovim"
  assert_equals "$NVIM_REPORT" "done" "mapped twice in src/neovim"
  assert_equals "$(<"$MATCHER/version")" v1.0.0 "blink.cmp wrote into the installed plugin"
  # The check saw the real config, including the files that load late.
  for file in keymaps/{core,debug,editing,lsp,navigation,plugins}.lua plugins/snippets.lua; do
    assert_contains "$NVIM_FILES" "$file"
  done
}

run_test_functions
run_tests
rc=$?
rm -rf "$SANDBOX" "${TEST_TMP_DIR:A}"/fixture-{nvim,lazy}
exit $rc
