#!/usr/bin/env zsh
# Test: what the pages in doc/guides/editor tell you to type exists, and the settings they name are
# the ones in use.
#
# Boots the whole configuration in headless Neovim with a private HOME and compares it with the
# pages. The installed plugins are only read: Mason is replaced by a stand-in, and CI=true keeps
# lazy.nvim from installing anything. The cortex command lines are parsed, but not run.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"

setup_test
setopt extended_glob

export GUIDES="$DOTFILES_DIR/doc/guides/editor"
# The pages that these tests cover
pages=(blink.md codecompanion.md cortex.md)

plugin_data="${XDG_DATA_HOME:-$HOME/.local/share}/nvim"
# The shims of pyenv look for their installation in HOME.
[[ -z "${PYENV_ROOT:-}" && -d "$HOME/.pyenv" ]] && export PYENV_ROOT="$HOME/.pyenv"
sandbox="${TEST_TMP_DIR:A}/editor-guides"
mkdir -p "$sandbox/files"

describe "Editor guides"

# GitHub's name for the anchor of a heading
heading_anchor() {
  local text="${(L)1##\#\# }"
  print -r -- "${${text//[^[:alnum:] _-]/}// /-}"
}

test_relative_links_resolve() {
  local page line link target anchor heading
  local -a broken anchors
  local -i checked=0
  for page in $pages; do
    while IFS= read -r line; do
      while [[ "$line" =~ '(\]\(|href=")([^)"]+)' ]]; do
        link="$match[2]"
        line="${line#*"$MATCH"}"
        [[ "$link" == [a-z]##:* ]] && continue
        checked+=1
        target="$GUIDES/${link%%\#*}"
        [[ "$link" == \#* ]] && target="$GUIDES/$page"
        if [[ ! -e "$target" ]]; then
          broken+=("$page: $link")
        elif [[ "$link" == *\#* ]]; then
          anchor="${link#*\#}"
          anchors=()
          while IFS= read -r heading; do
            anchors+=("$(heading_anchor "$heading")")
          done < <(grep -E '^#+ ' "$target")
          (( $anchors[(Ie)$anchor] )) || broken+=("$page: $link")
        fi
      done
    done <"$GUIDES/$page"
  done
  (( checked > 0 )) || { fail "no links found"; return 1; }
  (( $#broken == 0 )) || fail "broken links: ${(j:, :)broken}"
}

test_paths_in_the_repository_exist() {
  # Not as a part of another path, such as ~/.config/nvim
  local pattern='(^|[^[:alnum:]_./-])(~/\.dotfiles/)?(src|config|test|doc)/[[:alnum:]_./-]+'
  local page item
  local -a missing
  local -i checked=0
  for page in $pages; do
    for item in ${(f)"$(grep -oE "$pattern" "$GUIDES/$page")"}; do
      item="${item#[^[:alnum:]\~]}"
      checked+=1
      [[ -e "$DOTFILES_DIR/${item#\~/.dotfiles/}" ]] || missing+=("$page: $item")
    done
  done
  (( checked > 0 )) || { fail "no paths found"; return 1; }
  (( $#missing == 0 )) || fail "missing: ${(j:, :)missing}"
}

# --- Neovim -----------------------------------------------------------------

cat >"$sandbox/before.lua" <<'LUA'
local function nothing() end
vim.lsp.enable = nothing
-- The byte-code cache puts a file's whole path in one file name, which gets too long here.
vim.loader.enable = nothing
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
-- A test must not download blink.cmp's matcher.
package.preload["plugins.completion"] = function()
  local options = dofile(vim.fn.stdpath("config") .. "/plugins/completion.lua")
  options.fuzzy.prebuilt_binaries = { download = false }
  return options
end
LUA

# Writes one line per finding to the file $REPORT, and "done" at the end.
cat >"$sandbox/compare.lua" <<'LUA'
local mac = vim.fn.has("mac") == 1
local report = {}
local function say(...)
  table.insert(report, table.concat({ ... }, " "))
end

local function read(page)
  return vim.fn.readfile(vim.env.GUIDES .. "/" .. page)
end

-- The body of the table whose first column has this title: a list of rows, and the text of their
-- cells without backquotes
local function rows_of(page, title)
  local rows
  for _, line in ipairs(read(page)) do
    local cells = line:gsub("`", ""):match("^|(.*)|$")
    local row = cells and vim.tbl_map(vim.trim, vim.split(cells, "|"))
    if row and row[1] == title then
      rows = {}
    elseif rows and not row then
      break
    elseif rows and not row[1]:match("^%-+$") then
      table.insert(rows, row)
    end
  end
  if not rows then
    say(page, "has no table that starts with", title)
  end
  return rows or {}
end

local checks = {}

function checks.typed(pages)
  -- Live leader mappings of any mode, with <Space> for the leader
  local live = {}
  for _, mode in ipairs({ "n", "x" }) do
    for _, map in ipairs(vim.api.nvim_get_keymap(mode)) do
      live[vim.fn.keytrans(map.lhsraw)] = true
    end
  end
  local function is_mapped(key)
    key = vim.api.nvim_replace_termcodes(key:gsub("<leader>", "<Space>"), true, true, true)
    key = vim.fn.keytrans(key)
    for lhs in pairs(live) do
      if vim.startswith(lhs, key) then
        return true
      end
    end
    return false
  end

  local checked = 0
  for page in vim.gsplit(pages, " ") do
    for _, line in ipairs(read(page)) do
      local codes = { line:match("^:.*") }
      vim.list_extend(codes, vim.iter(line:gmatch("`([^`]+)`")):totable())
      for _, code in ipairs(codes) do
        local command, key = code:match("^:(%a+)"), code:match("^<leader>%S+")
        checked = checked + ((command or key) and 1 or 0)
        -- Commands and keys that only macOS has say so on the same line.
        if mac or not line:find("macOS", 1, true) then
          if command and vim.fn.exists(":" .. command) ~= 2 then
            say(page, "mentions :" .. command .. ", which does not exist")
          end
          if key and not is_mapped(key) then
            say(page, "mentions", key .. ", which is not mapped")
          end
        end
      end
    end
  end
  assert(checked > 0, "the pages could not be read")
end

function checks.completion()
  -- blink.cmp maps its keys in a buffer when insert mode starts there.
  local config = require("blink.cmp.config")
  local live = {}
  vim.wait(10000, function()
    vim.api.nvim_exec_autocmds("InsertEnter", {})
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, "i")) do
      if vim.startswith(map.desc or "", "blink.cmp: ") then
        live[vim.fn.keytrans(map.lhsraw):lower()] = true
      end
    end
    return next(live) ~= nil
  end, 20)
  assert(next(live), "blink.cmp mapped no key")

  local documented = {}
  for _, row in ipairs(rows_of("blink.md", "Key")) do
    for key in row[1]:gmatch("<[^>]+>") do
      key = vim.fn.keytrans(vim.api.nvim_replace_termcodes(key, true, true, true)):lower()
      documented[key] = true
      if not live[key] then
        say("blink.md lists", key .. ", which blink.cmp does not map")
      end
    end
  end
  for key in vim.spairs(live) do
    if not documented[key] then
      say("blink.md does not list", key)
    end
  end

  local sources = vim.tbl_map(function(row) return row[1] end, rows_of("blink.md", "Source"))
  local expected = table.concat(config.sources.default, ", ")
  if table.concat(sources, ", ") ~= expected then
    say("blink.md does not list the sources in this order:", expected)
  end

  vim.cmd("edit note.md")
  local text = table.concat(read("blink.md"), " ")
  for _, value in ipairs({
    config.completion.documentation.auto_show_delay_ms .. " ms",
    config.sources.min_keyword_length({ bufnr = 0 }) .. " characters",
    "at most " .. config.sources.providers.buffer.max_items,
  }) do
    if not text:find(value, 1, true) then
      say("blink.md does not say:", value)
    end
  end
end

function checks.assistant()
  local page = "codecompanion.md"
  local system = mac and "macOS" or "Linux"
  local function in_use()
    return vim.g.codecompanion_adapter, vim.g.codecompanion_model
  end

  require("codecompanion")
  local options = require("codecompanion.config")
  local adapter, model = in_use()
  local url = options.adapters.http[adapter]().env.url
  local row = vim.iter(rows_of(page, "System")):find(function(cells)
    return cells[1] == system
  end)
  if not vim.deep_equal(row, { system, adapter, model, url }) then
    say(page, "does not say that", system, "uses", adapter, model, url)
  end

  for _, name in ipairs({ "chat", "inline", "cmd", "background" }) do
    if options.interactions[name].adapter ~= adapter then
      say(name, "does not use the local adapter")
    end
  end

  local rows = rows_of(page, "Command")
  for _, cells in ipairs(rows) do
    vim.cmd(cells[1]:sub(2))
    local _, selected = in_use()
    local stated = cells[mac and 2 or 3]
    if stated ~= selected then
      say(page, "says that", cells[1], "selects", stated .. ", not", selected)
    end
  end
end

local ok, err = xpcall(function()
  vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" })
  checks[vim.env.CHECK](vim.env.PAGES)
end, debug.traceback)
say(ok and "done" or err)
vim.fn.writefile(vim.split(table.concat(report, "\n"), "\n"), vim.env.REPORT)
vim.cmd("qall!")
LUA

# Compare the pages with the configured Neovim. Usage: compare_in_neovim <check>
compare_in_neovim() {
  if ! command -v nvim >/dev/null 2>&1; then
    skip "nvim is not installed"
    return 77
  fi
  if ! XDG_DATA_HOME="${plugin_data:h}" nvim_plugins_synced; then
    skip "the Neovim plugins are not installed"
    return 77
  fi

  local home="$sandbox/$1/home" entry output
  mkdir -p "$home/.config/nvim" "$home/.cache"
  mkdir -p "$home/.local/share/nvim" "$home/.local/state/nvim/lazy"
  # A copy of the lockfile, because lazy.nvim writes it next to the configuration
  for entry in "$DOTFILES_DIR"/src/neovim/*; do
    [[ "${entry:t}" == lazy-lock.json ]] || ln -s "$entry" "$home/.config/nvim/${entry:t}"
  done
  cp "$DOTFILES_DIR/src/neovim/lazy-lock.json" "$home/.config/nvim/"
  ln -s "$plugin_data/lazy" "$home/.local/share/nvim/lazy"
  [[ -d "$plugin_data/site" ]] && ln -s "$plugin_data/site" "$home/.local/share/nvim/site"
  # A fresh time of the last check keeps lazy.nvim from fetching updates.
  print "{\"checker\":{\"last_check\":$(date +%s)}}" >"$home/.local/state/nvim/lazy/state.json"
  # Dotfiles without a private clone, so that this is a personal machine
  mkdir -p "$sandbox/$1/dotfiles"
  ln -s "$DOTFILES_DIR/src" "$sandbox/$1/dotfiles/src"

  output="$(
    cd "$sandbox/files" || exit 1
    unset NVIM NVIM_APPNAME VIMRUNTIME TMUX KITTY_LISTEN_ON MACHINE_TYPE HOSTNAME
    export HOME="$home" XDG_CONFIG_HOME="$home/.config" XDG_CACHE_HOME="$home/.cache"
    export XDG_DATA_HOME="$home/.local/share" XDG_STATE_HOME="$home/.local/state"
    DOTFILES="$sandbox/$1/dotfiles" CI=true CHECK="$1" PAGES="$pages" REPORT="$sandbox/$1/report" \
      timeout 90 nvim --headless -i NONE --cmd "luafile $sandbox/before.lua" \
      -c "luafile $sandbox/compare.lua" 2>&1 </dev/null
  )"
  [[ -f "$sandbox/$1/report" ]] || { fail "the comparison did not finish: $output"; return 1; }
  assert_equals "$(<"$sandbox/$1/report")" "done"
}

test_commands_and_keys_exist() {
  compare_in_neovim typed
}

test_completion_page_matches_the_configuration() {
  compare_in_neovim completion
}

test_codecompanion_page_matches_the_configuration() {
  compare_in_neovim assistant
}

# --- cortex -----------------------------------------------------------------

test_cortex_command_lines_are_valid() {
  local missing output
  export PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$DOTFILES_DIR/src/cortex"
  # The last line of a traceback names the package
  if ! missing="$(python3 -c 'import cortex.cli' 2>&1)"; then
    skip "python3 lacks a package of src/cortex/setup.py: ${missing##*$'\n'}"
    return 77
  fi

  output="$(
    cd "$sandbox/files" && HOME="$sandbox/files" python3 - "$GUIDES"/$^pages 2>&1 <<'PYTHON'
import re
import shlex
import sys
from pathlib import Path

import click
from cortex.cli import cli
from cortex.config import StateDir

# Parse a command line completely, and then do nothing
for command in (cli, *cli.commands.values()):
    command.callback = None

pages = {path.name: path.read_text() for path in map(Path, sys.argv[1:])}
problems, used = [], set()
for page, text in pages.items():
    found = re.findall(r"`(cortex [^`\n]+)`", text)
    for block in re.findall(r"^```bash\n(.*?)^```", text, re.M | re.S):
        found += re.findall(r"^cortex\b.*", block, re.M)
    found += re.findall(r"\$\((cortex .*?)\)", text)
    for line in found:
        # A placeholder such as <path> stands for some value; "." is also a path that exists
        words = shlex.split(re.sub(r"<[^>]+>", ".", line), comments=True)[1:]
        used.add((page, *words[:1]))
        try:
            cli.main(words, prog_name="cortex", standalone_mode=False)
        except click.ClickException as error:
            problems.append(f"{page}: {line}: {error.format_message()}")

for name in cli.commands:
    if ("cortex.md", name) not in used:
        problems.append(f"cortex.md does not mention cortex {name}")

state = StateDir()
for path in (state.state_file, state.env_file, state.logs_dir, state.pid_file("mlx")):
    if path.name.replace("mlx", "*") not in pages["cortex.md"]:
        problems.append(f"cortex.md does not mention {path.name} in the state directory")
sys.exit("\n".join(problems) or 0)
PYTHON
  )"
  assert_success $? "$output"
}

run_test_functions
run_tests
rc=$?
cleanup_test
exit $rc
