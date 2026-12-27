#!/usr/bin/env zsh
# Behavioral tests for src/neovim/plugins.lua
#
# Boots the whole configuration in headless Neovim with a private HOME, then presses keys, runs
# commands and reads the result. The installed plugins are only read: Mason is replaced by a
# stand-in, CI=true keeps lazy.nvim from installing anything, and blink.cmp uses the matcher that
# it does not have to download. curl always fails.
#
# Style guide: https://google.github.io/styleguide/shellguide.html

source "${0:A:h:h:h}/lib/test_helpers.zsh"

if ! command -v nvim &>/dev/null; then
  echo "Skipped: nvim is not installed"
  exit 77
fi
if ! nvim_plugins_synced; then
  echo "Skipped: the Neovim plugins are not installed"
  exit 77
fi

setup_test
describe "Neovim Plugin Spec Behavior"

# =============================================================================
# SANDBOX
# =============================================================================

LAZY_ROOT="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/lazy"
SANDBOX="${TEST_TMP_DIR:A}/sandbox"
export HOME="$SANDBOX/home"
export XDG_CONFIG_HOME="$HOME/.config" XDG_CACHE_HOME="$HOME/.cache"
export XDG_STATE_HOME="$HOME/.local/state" XDG_DATA_HOME="$HOME/.local/share"
export CI=true
unset NVIM NVIM_LISTEN_ADDRESS VIRTUAL_ENV CONDA_PREFIX KITTY_LISTEN_ON TMUX
mkdir -p "$XDG_CONFIG_HOME" "$XDG_STATE_HOME/nvim/lazy" "$SANDBOX"/{files,no_network}
ln -s "$DOTFILES_DIR/src/neovim" "$XDG_CONFIG_HOME/nvim"
print '#!/bin/sh\nexit 7' >"$SANDBOX/no_network/curl"
chmod +x "$SANDBOX/no_network/curl"
export PATH="$SANDBOX/no_network:$PATH"

# The installed plugins, with a matcher for blink.cmp that belongs to another release. blink.cmp
# would download the right one into its directory, and note in the file version that it did.
MATCHER="$XDG_DATA_HOME/nvim/lazy/blink.cmp/target/release"
mkdir -p "$MATCHER"
touch "$MATCHER"/libblink_cmp_fuzzy.{dylib,so}
print -n v1.0.0 >"$MATCHER/version"
# lazy.nvim does not take a link for a plugin, so only the entries of each one are links.
for plugin in "$LAZY_ROOT"/*(-/); do
  mkdir -p "$XDG_DATA_HOME/nvim/lazy/${plugin:t}"
  links=("$plugin"/*(DN))
  links=("${(@)links:#*/blink.cmp/target}")
  if (( ${#links} )); then
    ln -s "${links[@]}" "$XDG_DATA_HOME/nvim/lazy/${plugin:t}/"
  fi
done

mkdir -p "$XDG_DATA_HOME/nvim/site"
for name in parser queries; do
  if [[ -d "${LAZY_ROOT:h}/site/$name" ]]; then
    ln -s "${LAZY_ROOT:h}/site/$name" "$XDG_DATA_HOME/nvim/site/$name"
  fi
done

# The dotfiles as a personal machine sees them (no private clone) and as a work machine of the
# company "acme" does.
mkdir -p "$SANDBOX"/{personal,work,broken}
for root in personal work broken; do
  ln -s "$DOTFILES_DIR/src" "$SANDBOX/$root/src"
done
for root in work broken; do
  mkdir -p "$SANDBOX/$root/.dotfiles.private"/{config,companies/acme/neovim}
  print '{"*": "acme"}' >"$SANDBOX/$root/.dotfiles.private/config/hosts.json"
done
mkdir -p "$SANDBOX/acme-internal.nvim"
print "return { get_specs = function()
  return { { name = 'acme-internal.nvim', dir = '$SANDBOX/acme-internal.nvim' } }
end }" >"$SANDBOX/work/.dotfiles.private/companies/acme/neovim/acme-plugins.lua"
# "acme" sets up its own language servers on the machine in work, and none on the one in broken.
mkdir -p "$SANDBOX"/{work,broken}/.dotfiles.private/lib
print 'return { setup = function() return true end }' \
  >"$SANDBOX/work/.dotfiles.private/lib/lsp-override.lua"
print 'return { setup = function() vim.g.work_lsp_override = nil end }' \
  >"$SANDBOX/broken/.dotfiles.private/lib/lsp-override.lua"
print 'error("broken on purpose")' \
  >"$SANDBOX/broken/.dotfiles.private/companies/acme/neovim/acme-plugins.lua"

cat >"$SANDBOX/before.lua" <<'LUA'
-- Runs before the configuration. Reports three debug adapters as installed.
_G.notifications = {}
vim.notify = function(msg, level)
  table.insert(_G.notifications, { msg = tostring(msg), level = level })
end
local function nothing() end
vim.lsp.enable = nothing
-- The byte-code cache puts a file's whole path in one file name, which gets too long when the
-- temporary directory is nested deeply.
vim.loader.enable = nothing
-- With its other matcher, blink.cmp can write into the installed plugin.
package.preload["plugins.completion"] = function()
  local options = dofile(vim.fn.stdpath("config") .. "/plugins/completion.lua")
  options.fuzzy.implementation = "lua"
  return options
end

if vim.env.PROBE_MASON == "real" then
  dofile(vim.env.SANDBOX .. "/before_mason.lua")
  return
end
local registry = {
  refresh = nothing,
  on = nothing,
  sources = { append = nothing },
  get_installed_package_names = function()
    return { "debugpy", "codelldb", "js-debug-adapter" }
  end,
  has_package = function()
    return false
  end,
  get_package = function(name)
    return {
      name = name,
      is_installed = function()
        return true
      end,
    }
  end,
}
for name, module in pairs({
  ["mason"] = { setup = nothing },
  ["mason-lspconfig"] = { setup = nothing },
  ["mason-registry"] = registry,
}) do
  package.preload[name] = function()
    return module
  end
end
LUA

cat >"$SANDBOX/helpers.lua" <<'LUA'
-- Prints one "key=value" line per fact.
function _G.out(key, value)
  io.stdout:write(("\n%s=%s\n"):format(key, tostring(value)))
end

function _G.is_loaded(name)
  return require("lazy.core.config").plugins[name]._.loaded ~= nil
end

function _G.press(keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, true, true), "xt", false)
end

-- Opens a file with the given lines, puts the cursor at the start and returns the buffer.
function _G.open(name, lines)
  local path = vim.env.SANDBOX .. "/files/" .. name
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile(lines, path)
  vim.cmd("edit! " .. vim.fn.fnameescape(path))
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  return vim.api.nvim_get_current_buf()
end

function _G.text()
  return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "|")
end

local ok, err = xpcall(dofile, debug.traceback, vim.env.PROBE)
out("finished", ok and "yes" or err:gsub("\n", " "))
vim.cmd("qall!")
LUA

export SANDBOX
typeset -A fact

# Runs the Lua on stdin inside the booted configuration and fills `fact` with what it prints.
# Usage: probe <personal|work|broken> <<'LUA' ... LUA
probe() {
  export PROBE="$SANDBOX/probe.lua"
  cat >"$PROBE"
  fact=()
  local line output
  output=$(DOTFILES="$SANDBOX/$1" timeout 60 nvim --headless -i NONE \
    --cmd "luafile $SANDBOX/before.lua" -c "luafile $SANDBOX/helpers.lua" 2>"$SANDBOX/stderr")
  for line in "${(f)output}"; do
    [[ "$line" == *=* ]] && fact[${line%%=*}]="${line#*=}"
  done
  if [[ "${fact[finished]-}" != yes ]]; then
    test_case "The probe runs to the end"
    fail "${fact[finished]-no result}: $(<"$SANDBOX/stderr")"
  fi
}

# Usage: expect_fact <description> <key> <value>
expect_fact() {
  test_case "$1"
  assert_equals "${fact[$2]-(not reported)}" "$3" && pass
}

# =============================================================================
# LOADING
# =============================================================================

probe personal <<'LUA'
local on_demand = {
  "telescope.nvim",
  "telescope-symbols.nvim",
  "codecompanion.nvim",
  "sniprun",
  "LuaSnip",
  "friendly-snippets",
}
out("loaded_at_startup", table.concat(vim.tbl_filter(is_loaded, on_demand), " "))

-- Every command the plugins define must exist before the plugin is loaded, and the other way
-- round: a stub for a command the plugin does not have would fail when it is used.
local stubs = {}
for _, prefix in ipairs({ "Telescope", "CodeCompanion", "Snip" }) do
  stubs[prefix] = vim.fn.getcompletion(prefix, "command")
end
vim.cmd("SnipClose")
out("snip_close_loads_sniprun", is_loaded("sniprun"))
local jobs = vim.tbl_filter(function(pid)
  local process = vim.api.nvim_get_proc(pid)
  return process ~= nil and process.name:find("sniprun", 1, true) ~= nil
end, vim.api.nvim_get_proc_children(vim.fn.getpid()))
out("sniprun_jobs", #jobs)
require("lazy").load({ plugins = { "telescope.nvim", "codecompanion.nvim" } })
for prefix, before in pairs(stubs) do
  local after = vim.fn.getcompletion(prefix, "command")
  out("commands_" .. prefix, #after > 0 and vim.deep_equal(before, after))
end

out("symbols_loaded", is_loaded("telescope-symbols.nvim"))
out("emoji_source", #vim.api.nvim_get_runtime_file("data/telescope-sources/emoji.json", true))
LUA

expect_fact "Telescope, CodeCompanion, SnipRun and LuaSnip stay unloaded at startup" \
  loaded_at_startup ""
expect_fact "Telescope's command exists before it loads" commands_Telescope true
expect_fact "CodeCompanion's commands exist before it loads" commands_CodeCompanion true
expect_fact "SnipRun's commands exist before it loads" commands_Snip true
expect_fact "Running a SnipRun command loads the plugin" snip_close_loads_sniprun true
expect_fact "SnipRun starts no process until code is run" sniprun_jobs 0
expect_fact "Telescope brings its symbol sources along" symbols_loaded true
expect_fact "The emoji source is found" emoji_source 1

probe personal <<'LUA'
vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" })
require("lazy").load({ plugins = { "sniprun" } })
local ranges = {}
vim.api.nvim_create_user_command("SnipRun", function(command)
  ranges[#ranges + 1] = command.line1 .. "-" .. command.line2
end, { range = true })

open("run.lua", { "local a = 1", "local b = 2", "local c = 3" })
press("jVj<Space>cr")
out("selection", table.concat(ranges, " "))

-- Select mode is where a snippet waits for the text of a placeholder, which may start with a
-- space.
open("placeholder.lua", { "placeholder" })
press("viw<C-g><Space>creates")
out("typed_over", text())
out("runs", #ranges)
local taken = {}
for _, map in ipairs(vim.api.nvim_get_keymap("s")) do
  if vim.startswith(map.lhs, " ") then
    taken[#taken + 1] = map.lhs
  end
end
out("select_mode_maps", table.concat(taken, ","))
LUA

expect_fact "<leader>cr runs the selected lines" selection 2-3
expect_fact "Text with a leading space replaces a placeholder" typed_over " creates"
expect_fact "Typing it runs no code" runs 1
expect_fact "No leader key takes typed text in Select mode" select_mode_maps ""

# For these plugins the stubs and the commands the plugin defines must agree in both directions.
probe personal <<'LUA'
local function commands()
  return vim.api.nvim_get_commands({})
end
-- fugitive keeps these names only to say what replaced them, or as a second spelling.
local outdated = { "Gremove", "Gdelete", "Gmove", "Grename", "Gbrowse", "GcLog", "GlLog" }
local names = { "aerial.nvim", "diffview.nvim", "vim-fugitive", "minuet-ai.nvim", "nvim-dap" }
for _, name in ipairs(names) do
  local plugin = require("lazy.core.config").plugins[name]
  local before = commands()
  out("loaded_" .. name, is_loaded(name))
  require("lazy").load({ plugins = { name } })
  local after = commands()
  local without_stub = vim.tbl_filter(function(command)
    return not before[command]
      and not vim.list_contains(outdated, command)
      and not command:find("^Plenary") -- of a dependency
  end, vim.tbl_keys(after))
  local without_command = vim.tbl_filter(function(command)
    return not after[command]
  end, vim.iter({ plugin.cmd or {} }):flatten():totable())
  out("no_stub_" .. name, table.concat(without_stub, " "))
  out("no_command_" .. name, table.concat(without_command, " "))
end
LUA

for name in aerial.nvim diffview.nvim vim-fugitive minuet-ai.nvim nvim-dap; do
  expect_fact "$name is not loaded at startup" loaded_$name false
  expect_fact "Every command of $name works before it is loaded" no_stub_$name ""
  expect_fact "$name defines every command that loads it" no_command_$name ""
done

probe personal <<'LUA'
vim.cmd("Minuet change_preset claude")
out("minuet_provider", require("minuet").config.provider)

-- Lua, because its parser comes with Neovim. A CI runner has no others.
open("symbols.lua", { "local x = 1", "function one()", "end", "function two()", "end" })
local function line_after(keys)
  press(keys)
  -- The first use loads aerial, which then waits for its symbols.
  local before = vim.api.nvim_win_get_cursor(0)[1]
  vim.wait(1000, function()
    return vim.api.nvim_win_get_cursor(0)[1] ~= before
  end, 5)
  return vim.api.nvim_win_get_cursor(0)[1]
end
out("next_symbol", line_after("<Space>cn"))
LUA

expect_fact "A Minuet preset can be chosen before the first insert" minuet_provider claude
expect_fact "<leader>cn jumps to a symbol in a fresh session" next_symbol 2

probe personal <<'LUA'
out("format_before", vim.fn.exists(":Format"))
vim.cmd("silent ConformInfo")
out("conform_loaded", is_loaded("conform.nvim"))
out("format_after", vim.fn.exists(":Format"))

out("inverse_search", vim.fn.exists(":VimtexInverseSearch"))
out("vimtex_cache", vim.g.vimtex_cache_root == vim.fn.stdpath("cache") .. "/vimtex")
open("paper.tex", { "\\documentclass{article}", "\\begin{document}", "\\end{document}" })
out("tex_buffer", vim.b.vimtex ~= nil)
out("tex_options", ("%s %s %s"):format(vim.bo.textwidth, vim.wo.foldexpr, vim.wo.conceallevel))
LUA

expect_fact ":Format exists at startup" format_before 2
expect_fact ":ConformInfo loads conform.nvim" conform_loaded true
expect_fact ":Format is still the real command after conform.nvim loads" format_after 2
expect_fact "A PDF viewer can call :VimtexInverseSearch with no TeX file open" inverse_search 2
expect_fact "VimTeX is configured before it starts" vimtex_cache true
expect_fact "VimTeX takes over a TeX buffer" tex_buffer true
expect_fact "A TeX buffer gets the options of the configuration" \
  tex_options "100 vimtex#fold#level(v:lnum) 2"

probe personal <<'LUA'
out("update_checker", require("lazy.core.config").options.checker.enabled)

open("notes.md", { "# Title" })
local function preview_commands()
  return table.concat(vim.tbl_filter(function(name)
    return vim.startswith(name, "MarkdownPreview")
  end, vim.fn.getcompletion("MarkdownPreview", "command")), " ")
end
-- Stopping a preview that does not run needs no browser and no server.
vim.cmd("MarkdownPreviewStop")
out("preview_commands", preview_commands())

open("jump.lua", { "if x then", "  y()", "end" })
press("%")
out("end_of_if", vim.api.nvim_win_get_cursor(0)[1])
open("jump.html", { "<div>", "<p>text</p>", "</div>" })
vim.api.nvim_win_set_cursor(0, { 1, 1 })
press("%")
out("closing_tag", vim.api.nvim_win_get_cursor(0)[1])
LUA

expect_fact "No update check runs in the background" update_checker false
expect_fact "The preview commands survive their first use" \
  preview_commands "MarkdownPreview MarkdownPreviewStop MarkdownPreviewToggle"
expect_fact "% jumps from if to end" end_of_if 3
expect_fact "% jumps from an HTML tag to its closing tag" closing_tag 3

# Snippets have to work in the buffer that was open before LuaSnip was loaded, and in later ones.
probe personal <<'LUA'
open("first.lua", { "" })
local function snippets(filetype)
  return #require("luasnip").get_snippets(filetype)
end
press("ix")
out("luasnip_after_insert", is_loaded("LuaSnip"))
out("snippets_of_open_buffer", snippets("lua") > 0)
open("second.py", { "" })
out("snippets_of_later_buffer", snippets("python") > 0)

-- Expand a snippet with the key of the configuration.
open("third.lua", { "" })
require("luasnip").add_snippets("lua", {
  require("luasnip").parser.parse_snippet("standin", "expanded($1)"),
})
press("istandin<C-l>")
out("expanded", text())
LUA

expect_fact "The first insert loads LuaSnip" luasnip_after_insert true
expect_fact "A buffer opened before that has its snippets" snippets_of_open_buffer true
expect_fact "So has a buffer opened after it" snippets_of_later_buffer true
expect_fact "<C-l> expands a snippet" expanded "expanded()"

probe personal <<'LUA'
local opened = 0
package.loaded["luasnip.extras.snippet_list"] = {
  open = function()
    opened = opened + 1
  end,
}
press("<Space>sl")
out("snippet_lists", opened)
LUA
expect_fact "<leader>sl asks for the snippet list in a fresh session" snippet_lists 1

# =============================================================================
# MASON
# =============================================================================

# A registry that knows the three tools of the spec, all of them installed. Only the download is
# replaced, by a stand-in that records which registries it was asked for.
mkdir -p "$XDG_DATA_HOME/nvim/mason/packages"/{stylua,shfmt,shellcheck}
registry="$XDG_DATA_HOME/nvim/mason/registries/github/mason-org/mason-registry"
mkdir -p "$registry"
print '{"version": "1", "checksums": {}}' >"$registry/info.json"
for name in stylua shfmt shellcheck; do
  print "{\"name\": \"$name\", \"description\": \"\", \"homepage\": \"\", \"licenses\": [],
    \"languages\": [], \"categories\": [], \"source\": {\"id\": \"pkg:generic/$name@1\"}}"
done | jq -s . >"$registry/registry.json"

facts_about_mason='
vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" })
vim.wait(200)
out("downloads", table.concat(_G.downloads or {}, " "))
out("registry_loaded", package.loaded["mason-registry"] ~= nil)
out("mason_set_up", package.loaded["mason"] ~= nil and package.loaded["mason"].has_setup)
out("border", package.loaded["mason.settings"]
  and package.loaded["mason.settings"].current.ui.border)
'
cat >"$SANDBOX/before_mason.lua" <<'LUA'
_G.downloads = {}
package.preload["mason-registry.installer"] = function()
  return {
    install = function(sources)
      table.insert(_G.downloads, sources:size())
      vim.fn.mkdir(vim.fs.dirname(sources:get_state_file()), "p")
      vim.fn.writefile({ sources:checksum(), tostring(os.time()) }, sources:get_state_file())
      return require("mason-core.result").success({})
    end,
  }
end
LUA

export PROBE_MASON=real
rm -f "$XDG_CACHE_HOME/nvim/mason-registry-update"
probe personal <<<"$facts_about_mason"
expect_fact "The first start downloads Mason's registry once" downloads 1
expect_fact "Mason's window has a rounded border" border rounded
probe personal <<<"$facts_about_mason"
expect_fact "The next start uses the registry it has" downloads ""
rm -f "$XDG_CACHE_HOME/nvim/mason-registry-update"
probe broken <<<"$facts_about_mason"
expect_fact "A work machine without its own servers sets up Mason" mason_set_up true
expect_fact "Such a machine downloads the registry" downloads 1
rm -f "$XDG_CACHE_HOME/nvim/mason-registry-update"
probe work <<<"$facts_about_mason"
expect_fact "A work machine with its own servers never asks Mason's registry" \
  registry_loaded false
probe work <<'LUA'
require("dap")
vim.wait(200)
out("downloads", table.concat(_G.downloads, " "))
LUA
expect_fact "Nor does its debugger" downloads ""

# lsp.lua names the servers to install, but it must not load Mason to do so: Mason waits for the UI.
probe personal <<'LUA'
local function mason_in_path()
  local bin = vim.fn.stdpath("data") .. "/mason/bin"
  return vim.iter(vim.split(vim.env.PATH, ":")):any(function(dir)
    return dir == bin
  end)
end
out("early", vim.iter({ "mason.nvim", "mason-lspconfig.nvim" }):any(is_loaded))
out("early_path", mason_in_path())
for _, name in ipairs({ "MasonUpdate", "LspInstall" }) do
  out("early_" .. name, vim.fn.exists(":" .. name))
end
local stubs = vim.fn.getcompletion("Mason", "command")
vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" })
out("late", is_loaded("mason.nvim") and require("mason").has_setup)
local wanted = require("mason-lspconfig.settings").current.ensure_installed
out("servers", #wanted > 0 and vim.deep_equal(wanted, require("lsp").mason_servers))
out("automatic_enable", require("mason-lspconfig.settings").current.automatic_enable)
out("mason_commands", vim.deep_equal(stubs, vim.fn.getcompletion("Mason", "command")))
out("late_LspInstall", vim.fn.exists(":LspInstall"))
LUA
expect_fact "Mason is not loaded at startup" early false
expect_fact "Its tools are found before it loads" early_path true
expect_fact ":MasonUpdate exists before it loads" early_MasonUpdate 2
expect_fact ":LspInstall exists before it loads" early_LspInstall 2
expect_fact "Mason is set up once the UI is there" late true
expect_fact "Mason is asked for the servers that lsp.lua names" servers true
expect_fact "Mason enables no server by itself" automatic_enable false
expect_fact "Mason's commands exist before and after it loads" mason_commands true
expect_fact ":LspInstall exists after it loads" late_LspInstall 2
unset PROBE_MASON

# The spec asks Mason for its tools only where nothing else provides them.
mkdir -p "$SANDBOX/system_bin" "$XDG_DATA_HOME/nvim/mason/bin"
for tool in "$SANDBOX/system_bin"/{stylua,shellcheck} "$XDG_DATA_HOME/nvim/mason/bin/shfmt"; do
  print '#!/bin/sh' >"$tool"
  chmod +x "$tool"
done
probe personal <<'LUA'
local requested = {}
local registry = require("mason-registry")
registry.refresh = function(callback)
  callback()
end
registry.get_package = function(name)
  return {
    is_installed = function()
      return false
    end,
    install = function()
      requested[#requested + 1] = name
    end,
  }
end
vim.env.PATH = vim.fn.stdpath("data") .. "/mason/bin:" .. vim.env.SANDBOX .. "/system_bin"
vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" })
out("requested", table.concat(requested, " "))
LUA
expect_fact "Mason installs only the tools that nothing else provides" requested shfmt
rm "$XDG_DATA_HOME/nvim/mason/bin/shfmt"

# =============================================================================
# DEBUGGING
# =============================================================================

probe personal <<'LUA'
vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" })
open("script.py", { "print(1)" })
out("dap_after_python", package.loaded["dap"] ~= nil)
open("note.txt", { "hello world foo" })
press("$")
require("lualine").statusline(true)
out("dap_after_statusline", package.loaded["dap"] ~= nil)

press("<Space>db")
out("text_after_toggle", text())
local breakpoints = require("dap.breakpoints").get()[vim.api.nvim_get_current_buf()] or {}
out("breakpoints", #breakpoints)
press("<Space>dbl")
out("breakpoint_list", ("%d listed, window %s"):format(
  #vim.fn.getqflist(),
  vim.fn.getqflist({ winid = 0 }).winid ~= 0 and "open" or "closed"
))
vim.cmd("cclose")
press("<Space>db")
out("text_after_second_toggle", text())

-- With the plugin loaded, each key must reach its function and leave the text alone.
local calls = {}
local function record(module, name, label)
  local target = module
  for part in name:gmatch("[^.]+%f[.]") do
    target = target[part]
  end
  target[name:match("[^.]+$")] = function(...)
    calls[#calls + 1] = label .. name .. "(" .. table.concat(
      vim.tbl_map(tostring, vim.tbl_filter(function(value)
        return type(value) == "string"
      end, { select(1, ...), select(2, ...), select(3, ...) })),
      ","
    ) .. ")"
    return { open = function() end }
  end
end
local dap, dapui, widgets = require("dap"), require("dapui"), require("dap.ui.widgets")
local virtual_text = require("nvim-dap-virtual-text")
for name in ([[toggle_breakpoint continue restart terminate close step_over step_into step_out
  down up clear_breakpoints list_breakpoints run_last run_to_cursor repl.open]]):gmatch("%S+") do
  record(dap, name, "")
end
dap.set_breakpoint = function(condition, _, message)
  calls[#calls + 1] = ("set_breakpoint(%s,%s)"):format(condition, message)
end
for _, name in ipairs({ "toggle", "open", "close", "eval" }) do
  record(dapui, name, "ui.")
end
for _, name in ipairs({ "hover", "preview" }) do
  record(widgets, name, "widgets.")
end
widgets.sidebar = function(view)
  local name = view == widgets.scopes and "scopes" or view == widgets.frames and "frames"
  calls[#calls + 1] = "widgets.sidebar(" .. tostring(name) .. ")"
  return { open = function() end }
end
record(virtual_text, "toggle", "text.")
vim.fn.input = function()
  return "typed"
end
vim.ui.input = function(_, on_confirm)
  on_confirm("typed")
end

local wrong = {}
for keys, expected in pairs({
  ["<Space>db"] = "toggle_breakpoint()",
  ["<Space>dB"] = "set_breakpoint(typed,nil)",
  ["<Space>dlp"] = "set_breakpoint(nil,typed)",
  ["<Space>dbc"] = "clear_breakpoints()",
  ["<Space>dbl"] = "list_breakpoints()",
  ["<Space>dc"] = "continue()",
  ["<Space>dr"] = "restart()",
  ["<Space>drl"] = "run_last()",
  ["<Space>dro"] = "run_to_cursor()",
  ["<Space>dt"] = "terminate()",
  ["<Space>dq"] = "close()",
  ["<Space>ds"] = "step_over()",
  ["<Space>di"] = "step_into()",
  ["<Space>do"] = "step_out()",
  ["<F10>"] = "step_over()",
  ["<F11>"] = "step_into()",
  ["<F12>"] = "step_out()",
  ["<Space>dj"] = "down()",
  ["<Space>dk"] = "up()",
  ["<Space>dR"] = "repl.open()",
  ["<Space>dE"] = "ui.eval(typed)",
  ["<Space>du"] = "ui.toggle()",
  ["<Space>dU"] = "ui.open()",
  ["<Space>dC"] = "ui.close()",
  ["<Space>de"] = "widgets.hover()",
  ["viw<Space>de"] = "widgets.hover()",
  ["<Space>dh"] = "widgets.hover()",
  ["<Space>dp"] = "widgets.preview()",
  ["<Space>dS"] = "widgets.sidebar(scopes)",
  ["<Space>dF"] = "widgets.sidebar(frames)",
  ["<Space>dvt"] = "text.toggle()",
}) do
  calls = {}
  press(keys)
  press("<Esc>")
  local got = table.concat(calls, " ")
  if got ~= expected or text() ~= "hello world foo" then
    wrong[#wrong + 1] = ("%s -> %s [%s]"):format(keys, got, text())
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "hello world foo" })
  end
end
table.sort(wrong)
out("wrong_debug_keys", table.concat(wrong, "; "))

-- What the prompts return when they are cancelled
vim.fn.input = function()
  return ""
end
vim.ui.input = function(_, on_confirm)
  on_confirm(nil)
end
calls = {}
for _, keys in ipairs({ "<Space>dB", "<Space>dlp", "<Space>dE" }) do
  press(keys)
end
out("calls_after_cancel", table.concat(calls, " "))

-- The statusline shows the session once there is one.
dap.session = function()
  return { config = { name = "Launch acme" } }
end
vim.o.columns = 200
local statusline = require("lualine").statusline(true)
out("session_in_statusline", statusline:find("Launch acme", 1, true) ~= nil)
LUA

expect_fact "Opening a Python file does not load the debugger" dap_after_python false
expect_fact "Drawing the statusline does not load the debugger" dap_after_statusline false
expect_fact "<leader>db in a text file leaves the text alone" text_after_toggle "hello world foo"
expect_fact "<leader>db sets a breakpoint" breakpoints 1
expect_fact "<leader>dbl shows the breakpoints" breakpoint_list "1 listed, window open"
expect_fact "<leader>db still works once the debugger is loaded" \
  text_after_second_toggle "hello world foo"
expect_fact "Every debug key calls its function" wrong_debug_keys ""
expect_fact "A debug key does nothing when its prompt is cancelled" calls_after_cancel ""
expect_fact "The statusline names a running debug session" session_in_statusline true

# nvim-dap fills in a new launch.json, so that file has to load it, and no other new file may.
probe personal <<'LUA'
vim.fn.mkdir(vim.env.SANDBOX .. "/files/new_project")
vim.cmd.cd(vim.env.SANDBOX .. "/files/new_project")
vim.cmd("edit .vscode/settings.json")
out("dap_after_new_file", is_loaded("nvim-dap"))
vim.cmd("edit .vscode/launch.json")
out("template", text():find('"configurations"', 1, true) ~= nil)
LUA
expect_fact "Another new file does not load the debugger" dap_after_new_file false
expect_fact "A new launch.json starts with a template" template true

# A debug adapter that accepts every request and starts no program.
cat >"$SANDBOX/adapter.lua" <<'LUA'
local seq = 0
local function send(message)
  seq = seq + 1
  message.seq = seq
  local body = vim.json.encode(message)
  io.stdout:write(("Content-Length: %d\r\n\r\n%s"):format(#body, body))
  io.stdout:flush()
end
while true do
  local header = io.stdin:read("*l")
  if not header then
    break
  end
  io.stdin:read("*l")
  local request = vim.json.decode(io.stdin:read(tonumber(header:match("%d+"))))
  send({
    type = "response",
    request_seq = request.seq,
    command = request.command,
    success = true,
    body = vim.empty_dict(),
  })
  if request.command == "launch" then
    send({ type = "event", event = "terminated" })
  end
end
LUA

probe personal <<'LUA'
-- Mason is loaded before anyone debugs. It would install its own tools from the registry below.
require("lazy").load({ plugins = { "mason.nvim" } })
local registry = require("mason-registry")
local installed = {}
registry.refresh = function(callback)
  callback(true, {})
end
registry.get_package = function(name)
  return {
    name = name,
    is_installed = function()
      return false
    end,
    install = function()
      installed[name] = true
      return { once = function() end }
    end,
  }
end

local dap = require("dap")
vim.wait(5000, function()
  return next(installed) ~= nil
end, 5)
local packages = vim.tbl_keys(installed)
table.sort(packages)
out("adapter_packages", table.concat(packages, " "))
local to_package = require("mason-nvim-dap.mappings.source").nvim_dap_to_package
local missing = {}
for _, configurations in pairs(dap.configurations) do
  for _, configuration in ipairs(configurations) do
    local kind = configuration.type == "pwa-node" and "js" or configuration.type
    if not installed[to_package[kind]] then
      missing[configuration.type] = true
    end
  end
end
out("adapters_never_installed", table.concat(vim.tbl_keys(missing), " "))

-- The debug windows open with a session and stay after it, so that its output can be read.
local function console_visible()
  return vim.iter(vim.api.nvim_list_wins()):any(function(win)
    return vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "dapui_console"
  end)
end
out("console_before", console_visible())
local ended = false
dap.listeners.after.event_terminated.test = function()
  ended = true
end
dap.adapters.stand_in = {
  type = "executable",
  command = vim.v.progpath,
  args = { "-i", "NONE", "-u", "NONE", "-l", vim.env.SANDBOX .. "/adapter.lua" },
}
dap.run({ type = "stand_in", request = "launch", name = "Stand-in" })
out("session_ended", (vim.wait(10000, function()
  return ended
end, 5)))
vim.wait(5000, console_visible, 5)
out("console_after", console_visible())
LUA

expect_fact "The first debug key installs the adapters" \
  adapter_packages "codelldb debugpy js-debug-adapter"
expect_fact "Every configured adapter is one that gets installed" adapters_never_installed ""
expect_fact "The debug windows are closed before a session" console_before false
expect_fact "The stand-in session runs and ends" session_ended true
expect_fact "Starting a session shows the program's console" console_after true

mkdir -p "$SANDBOX/files/project"/{.venv/bin,sub} "$SANDBOX/files"/{linked,plain/venv}
for python in "$SANDBOX/files/project/.venv/bin/python" "$SANDBOX/bin/python3"; do
  mkdir -p "${python:h}"
  print '#!/bin/sh' >"$python"
  chmod +x "$python"
done
ln -s ../project/.venv "$SANDBOX/files/linked/.venv"

PATH="$SANDBOX/bin:$PATH" probe personal <<'LUA'
require("lazy").load({ plugins = { "nvim-dap" } })
local configurations = require("dap").configurations
local function interpreter(file)
  open(file, { "print(1)" })
  local path = configurations.python[1].pythonPath
  path = type(path) == "function" and path() or path
  return path and vim.fs.relpath(vim.env.SANDBOX, path) or path
end
out("python_configurations", #configurations.python)
out("venv", interpreter("project/sub/main.py"))
out("linked_venv", interpreter("linked/main.py"))
out("no_venv", interpreter("plain/main.py"))
vim.env.CONDA_PREFIX = vim.env.SANDBOX .. "/conda"
out("conda", interpreter("project/sub/main.py"))
vim.env.VIRTUAL_ENV = vim.env.SANDBOX .. "/active"
out("active_venv", interpreter("project/sub/main.py"))
out("cpp_configured", #(configurations.cpp or {}) > 0)
LUA

expect_fact "Python has one debug configuration" python_configurations 1
expect_fact "Python is debugged with the project's .venv" venv files/project/.venv/bin/python
expect_fact "A symlinked .venv is found" linked_venv files/linked/.venv/bin/python
expect_fact "Without a virtual environment, python3 from PATH is used" no_venv bin/python3
expect_fact "An active conda environment wins over the project's .venv" conda conda/bin/python
expect_fact "An active virtual environment wins over everything" active_venv active/bin/python
expect_fact "Other debug adapters keep their default setup" cpp_configured true

mkdir -p "$SANDBOX/files/vscode"
print '{"version": "0.2.0", "configurations": [
  {"type": "debugpy", "request": "launch", "name": "Python", "program": "a.py"},
  {"type": "lldb", "request": "launch", "name": "Native", "program": "a.out"},
  {"type": "node", "request": "launch", "name": "Node", "program": "a.js"},
  {"type": "pwa-node", "request": "launch", "name": "New Node", "program": "a.js"}
]}' >"$SANDBOX/files/vscode/launch.json"

probe personal <<'LUA'
local dap = require("dap")
local missing = {}
local configs = require("dap.ext.vscode").getconfigs(vim.env.SANDBOX .. "/files/vscode/launch.json")
for _, config in ipairs(configs) do
  if not dap.adapters[config.type] then
    missing[#missing + 1] = config.type
  end
end
out("entries", #configs)
out("missing_adapters", table.concat(missing, " "))
out("debugpy", dap.adapters.debugpy ~= nil and dap.adapters.debugpy == dap.adapters.python)
out("lldb", dap.adapters.lldb ~= nil and dap.adapters.lldb == dap.adapters.codelldb)

-- js-debug-adapter only answers to its own type name.
local config, adapter = { type = "node" }, nil
if dap.adapters.node then
  dap.adapters.node(function(resolved)
    adapter = resolved
  end, config)
end
out("node_type", config.type)
out("node_command", adapter and adapter.executable.command)
for _, filetype in ipairs({ "javascript", "typescript" }) do
  local first = (dap.configurations[filetype] or {})[1] or {}
  out(filetype, ("%s %s"):format(first.type, first.program))
end
LUA
expect_fact "launch.json offers its entries" entries 4
expect_fact "Each of them has a debug adapter" missing_adapters ""
expect_fact "The type debugpy is the Python adapter" debugpy true
expect_fact "The type lldb is the CodeLLDB adapter" lldb true
expect_fact "The type node becomes the one js-debug-adapter knows" node_type pwa-node
expect_fact "The type node starts js-debug-adapter" node_command js-debug-adapter
expect_fact "A JavaScript file can be debugged" javascript 'pwa-node ${file}'
expect_fact "A TypeScript file can be debugged" typescript 'pwa-node ${file}'

# A Cargo workspace of two packages, in which only the first program has been built, and a
# stand-in for cargo that describes it.
cargo="$SANDBOX/files/cargo"
mkdir -p "$cargo"/{one/src/bin,two/src,target/debug} "$SANDBOX/cargo_bin" "$SANDBOX/files/native"
cargo="${cargo:A}"
print '[workspace]' >"$cargo/Cargo.toml"
touch "$cargo"/{one,two}/Cargo.toml
for name in one extra; do
  print '#!/bin/sh' >"$cargo/target/debug/$name"
  chmod +x "$cargo/target/debug/$name"
done
cat >"$SANDBOX/cargo.json" <<JSON
{"target_directory": "$cargo/target", "packages": [
  {"name": "one", "manifest_path": "$cargo/one/Cargo.toml", "targets": [
    {"name": "one_lib", "kind": ["lib"], "src_path": "$cargo/one/src/lib.rs"},
    {"name": "one", "kind": ["bin"], "src_path": "$cargo/one/src/main.rs"},
    {"name": "extra", "kind": ["bin"], "src_path": "$cargo/one/src/bin/extra.rs"}]},
  {"name": "two", "manifest_path": "$cargo/two/Cargo.toml", "targets": [
    {"name": "two", "kind": ["bin"], "src_path": "$cargo/two/src/main.rs"}]}]}
JSON
print '#!/bin/sh\ncat "$SANDBOX/cargo.json"' >"$SANDBOX/cargo_bin/cargo"
chmod +x "$SANDBOX/cargo_bin/cargo"
# macOS checks a program when it runs for the first time. That can take longer than the time that
# the spec gives to cargo.
"$SANDBOX/cargo_bin/cargo" >/dev/null

PATH="$SANDBOX/cargo_bin:$PATH" probe personal <<'LUA'
local dap = require("dap")
local files = vim.uv.fs_realpath(vim.env.SANDBOX .. "/files")
local offered, answer
vim.fn.input = function(_, default)
  offered = default
  return answer or default
end
-- The path that the prompt starts with for a file in a directory, relative to files/.
local function prompt(directory, file, reply)
  vim.cmd.cd(files .. "/" .. directory)
  open(file, { "" })
  answer = reply
  offered = nil
  local program = dap.configurations[vim.bo.filetype][1].program()
  answer = nil
  return offered and offered:gsub(vim.pesc(files) .. "/", ""), program
end

out("c_first", (prompt("native", "native/main.c", files .. "/native/build/app")))
out("c_second", (prompt("native", "native/main.c")))
out("cancelled", select(2, prompt("native", "native/main.c", "")) == dap.ABORT)
out("c_after_cancel", (prompt("native", "native/main.c")))
out("other_directory", (prompt("cargo", "cargo/main.c")))

out("rust_main", (prompt("cargo", "cargo/one/src/main.rs")))
out("rust_library", (prompt("cargo", "cargo/one/src/lib.rs")))
out("rust_extra", (prompt("cargo", "cargo/one/src/bin/extra.rs")))
prompt("native", "cargo/one/src/main.rs", files .. "/cargo/target/debug/example")
out("rust_changed", (prompt("cargo", "cargo/one/src/main.rs")))

-- "Run last" from another window, such as one of the debug windows
prompt("native", "cargo/one/src/bin/extra.rs")
vim.cmd.enew()
offered = nil
dap.configurations.rust[1].program()
out("rust_other_window", offered:gsub(vim.pesc(files) .. "/", ""))
LUA
expect_fact "The first prompt starts in the working directory" c_first native/
expect_fact "The next prompt starts with the last answer" c_second native/build/app
expect_fact "Cancelling the prompt starts nothing" cancelled true
expect_fact "A cancelled prompt is not remembered" c_after_cancel native/build/app
expect_fact "Another directory has its own last answer" other_directory cargo/
expect_fact "Rust offers the program of the package" rust_main cargo/target/debug/one
expect_fact "A library file offers the program of its package" \
  rust_library cargo/target/debug/one
expect_fact "A file with its own program offers that" rust_extra cargo/target/debug/extra
expect_fact "Another answer for a Rust program is kept" \
  rust_changed cargo/target/debug/example
expect_fact "The last program is offered from a window without a file" \
  rust_other_window cargo/target/debug/extra

rm "$cargo/target/debug/one"
PATH="$SANDBOX/cargo_bin:$PATH" probe personal <<'LUA'
local offered
vim.fn.input = function(_, default)
  offered = default
  return default
end
vim.cmd.cd(vim.env.SANDBOX .. "/files/cargo")
open("cargo/two/src/main.rs", { "" })
require("dap").configurations.rust[1].program()
out("not_built", offered == vim.fn.getcwd() .. "/")
vim.cmd.enew()
vim.bo.filetype = "rust"
offered = nil
require("dap").configurations.rust[1].program()
out("not_saved", offered == vim.fn.getcwd() .. "/")
open("cargo/two/src/main.rs", { "" })
vim.env.PATH = vim.env.SANDBOX .. "/nowhere"
offered = nil
require("dap").configurations.rust[1].program()
out("no_cargo", offered == vim.fn.getcwd() .. "/")
LUA
expect_fact "A Rust program that is not built is not offered" not_built true
expect_fact "A Rust buffer without a file has no program to offer" not_saved true
expect_fact "Without cargo the prompt starts in the working directory" no_cargo true

# =============================================================================
# EDITING
# =============================================================================

probe personal <<'LUA'
vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" })

local longer = {}
for _, map in ipairs(vim.api.nvim_get_keymap("x")) do
  if map.lhs:sub(1, 1) == "y" and map.lhs ~= "y" then
    longer[#longer + 1] = map.lhs
  end
end
out("visual_maps_after_y", table.concat(longer, " "))
for name, keys in pairs({ visual = "wviwS)", line = "yss)", motion = "wysiw)", delete = "ds(" }) do
  open("surround.txt", { name == "delete" and "(one two)" or "one two" })
  press(keys)
  out("surround_" .. name, text())
end

for name, case in pairs({
  zsh = { "a.zsh", "echo hi", "gcc" },
  conf = { "a.conf", "foo bar", "gcc" },
  lua = { "a.lua", "local a = 1", "gcc" },
  swift_line = { "a.swift", "let a = 1", "gcc" },
  swift_block = { "b.swift", "let a = 1", "gbc" },
}) do
  open(case[1], { case[2] })
  press(case[3])
  out("comment_" .. name, text())
end
LUA

expect_fact "y in Visual mode has no longer mapping to wait for" visual_maps_after_y ""
expect_fact "S surrounds the selection" surround_visual "one (two)"
expect_fact "yss surrounds the line" surround_line "(one two)"
expect_fact "ys still takes a motion" surround_motion "one (two)"
expect_fact "ds still deletes the surrounding" surround_delete "one two"
expect_fact "gcc comments a zsh line" comment_zsh "# echo hi"
expect_fact "gcc comments a conf line" comment_conf "# foo bar"
expect_fact "gcc comments a Lua line" comment_lua "-- local a = 1"
expect_fact "gcc comments a Swift line" comment_swift_line "// let a = 1"
expect_fact "gbc uses the block comment of a language without a parser" \
  comment_swift_block "/* let a = 1 */"

# The keys are typed into a second Neovim: only typed input keeps <C-i> and <Tab> apart.
probe personal <<'LUA'
local child = vim.fn.jobstart({
  vim.v.progpath, "--embed", "--headless", "-i", "NONE",
  "--cmd", "luafile " .. vim.env.SANDBOX .. "/before.lua",
}, { rpc = true })
local function remote(code)
  return vim.rpcrequest(child, "nvim_exec_lua", code, {})
end
local function where()
  return remote("return vim.fn.expand('%:t') .. ':' .. vim.fn.line('.')")
end
local function after_typing(keys, expected)
  vim.rpcrequest(child, "nvim_input", keys)
  vim.wait(5000, function()
    return where() == expected
  end, 10)
  return where()
end
for _, name in ipairs({ "jump_a.txt", "jump_b.txt" }) do
  vim.fn.writefile({ "1", "2", "3", "4" }, vim.env.SANDBOX .. "/files/" .. name)
end
remote([[
  vim.cmd.edit(vim.env.SANDBOX .. "/files/jump_b.txt")
  vim.cmd.edit(vim.env.SANDBOX .. "/files/jump_a.txt")
]])
vim.wait(5000, function()
  return remote("return vim.fn.exists(':BufferLineCycleNext')") == 2
end, 10)
out("last_line", after_typing("G", "jump_a.txt:4"))
out("jump_back", after_typing("<C-o>", "jump_a.txt:1"))
out("jump_forward", after_typing("<C-i>", "jump_a.txt:4"))
out("tab", after_typing("<Tab>", "jump_b.txt:1"))
out("shift_tab", after_typing("<S-Tab>", "jump_a.txt:4"))
vim.fn.jobstop(child)
LUA

expect_fact "G goes to the last line" last_line jump_a.txt:4
expect_fact "<C-o> jumps back" jump_back jump_a.txt:1
expect_fact "<C-i> jumps forward in the same file" jump_forward jump_a.txt:4
expect_fact "<Tab> goes to the next buffer" tab jump_b.txt:1
expect_fact "<S-Tab> goes to the previous buffer" shift_tab jump_a.txt:4

# =============================================================================
# STATUSLINE
# =============================================================================

probe personal <<'LUA'
vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" })
vim.o.columns = 160
local buf = open("status.txt", { "one", "two" })
vim.b[buf].gitsigns_status_dict = { added = 3, changed = 4, removed = 5 }
vim.lsp.get_clients = function()
  return { { name = "stand_in_ls" } }
end
local lualine = require("lualine")
local function shows(text)
  return lualine.statusline(true):find(text, 1, true) ~= nil
end
out("one_window", shows("+3") and shows("stand_in_ls"))
vim.cmd("vsplit")
vim.b[buf].gitsigns_status_dict = { added = 3, changed = 4, removed = 5 }
out("split", shows("+3") and shows("stand_in_ls"))
vim.cmd("only")
vim.o.columns = 70
out("narrow", shows("+3") or shows("stand_in_ls"))
vim.o.columns = 300

-- Every coloured item at once, compared with the highlight group it should follow.
vim.diagnostic.config({ virtual_text = false })
vim.diagnostic.set(vim.api.nvim_create_namespace("test"), buf, vim.tbl_map(function(severity)
  return { lnum = 0, col = 0, message = "", severity = severity }
end, { 1, 2, 2, 3, 3, 3, 4, 4, 4, 4 }))
vim.fn.reg_recording = function()
  return "q"
end
package.loaded["dap"] = {
  session = function()
    return { config = { name = "Launch acme" } }
  end,
}
vim.bo[buf].modified = true
vim.api.nvim_feedkeys("v", "nx!", false)
vim.fn.mode = function()
  return "v"
end
local groups = {
  ["+3"] = "GitSignsAdd",
  ["~4"] = "GitSignsChange",
  ["-5"] = "GitSignsDelete",
  ["\u{f00d} 1"] = "DiagnosticError",
  ["\u{f071} 2"] = "DiagnosticWarn",
  ["\u{f05a} 3"] = "DiagnosticInfo",
  ["\u{f0eb} 4"] = "DiagnosticHint",
  ["status.txt"] = "DiagnosticWarn",
  ["@q"] = "DiagnosticError",
  ["1L"] = "Statement",
  ["Launch acme"] = "DiagnosticWarn",
  ["stand_in_ls"] = "Function",
}
local function foreground(name)
  return vim.api.nvim_get_hl(0, { name = name, link = false }).fg
end
local seen = {}
for _, theme in ipairs({ "tokyonight-night", "tokyonight-day", "tokyonight-night" }) do
  vim.cmd.colorscheme(theme)
  vim.wait(50)
  local shown = vim.api.nvim_eval_statusline(
    lualine.statusline(true),
    { highlights = true, maxwidth = 300 }
  )
  local wrong = {}
  for text, group in pairs(groups) do
    local start = shown.str:find(text, 1, true)
    local actual
    for _, part in ipairs(shown.highlights) do
      if start and part.start < start then
        actual = foreground(part.group)
      end
    end
    if not actual or actual ~= foreground(group) then
      wrong[#wrong + 1] = ("%s is %s, %s is %s"):format(text, actual, group, foreground(group))
    end
  end
  table.sort(wrong)
  seen[#seen + 1] = #wrong == 0 and theme or theme .. ": " .. table.concat(wrong, "; ")
end
out("colours", table.concat(seen, " "))

-- kitty takes symbols from the Nerd Font only in the ranges of its configuration.
local ranges = {}
for line in io.lines(vim.env.DOTFILES .. "/src/kitty/kitty.conf") do
  for range in (line:match("^symbol_map%s+(%S+)") or ""):gmatch("[^,]+") do
    local first, last = range:match("^U%+(%x+)%-?U?%+?(%x*)$")
    first = tonumber(first, 16)
    ranges[#ranges + 1] = { first, tonumber(last, 16) or first }
  end
end
local unknown = {}
for _, code in ipairs(vim.fn.str2list(lualine.statusline(true))) do
  local private = code >= 0xE000 and code <= 0xF8FF or code >= 0xF0000
  if private and not vim.iter(ranges):any(function(range)
    return code >= range[1] and code <= range[2]
  end) then
    unknown[#unknown + 1] = ("U+%X"):format(code)
  end
end
out("symbol_ranges", #ranges > 0)
out("unknown_symbols", table.concat(unknown, " "))
LUA

expect_fact "A wide window shows git counts and language servers" one_window true
expect_fact "Splitting the window keeps them" split true
expect_fact "A narrow screen hides them" narrow false
expect_fact "Statusline colours follow the theme" \
  colours "tokyonight-night tokyonight-day tokyonight-night"
expect_fact "kitty.conf names the ranges of its symbols" symbol_ranges true
expect_fact "The terminal font has every symbol in the statusline" unknown_symbols ""

probe personal <<'LUA'
vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" })
vim.o.columns = 200
local lualine = require("lualine")
local installed = vim.tbl_keys(require("lazy.core.config").plugins)
local absent = {}
for _, extension in ipairs(lualine.get_config().extensions) do
  local built_in = extension == "quickfix" or extension == "man"
  if not built_in and not vim.iter(installed):any(function(plugin)
    return plugin:find(extension, 1, true) ~= nil
  end) then
    absent[#absent + 1] = extension
  end
end
out("absent_extensions", table.concat(absent, " "))

-- Neovim counts the selection too, but reads the whole file for it.
open("selection.txt", { "héllo wörld", "", "tab\there", "日本語 text", "e\u{301}x end" })
local function shown()
  return lualine.statusline(true):match("%d+L (%d+)C")
end
local wrong = {}
for _, keys in ipairs({
  "gg0v", "gg0vll", "gg0v$", "gg0vG", "gg0vG$", "G$vgg", "gg0jv", "gg0jjlv$jk",
  "gg0V", "gg0Vj", "GVgg", "gg0<C-v>jjl", "gg0<C-v>jjj$",
}) do
  vim.api.nvim_feedkeys(vim.keycode("<Esc>" .. keys), "nx!", false)
  local expected = tostring(vim.fn.wordcount().visual_chars)
  if shown() ~= expected then
    wrong[#wrong + 1] = ("%s: %s, not %s"):format(keys, shown(), expected)
  end
end
out("wrong_counts", table.concat(wrong, "; "))

local lines = {}
for number = 1, 20000 do
  lines[number] = ("local value_%d = call(argument, %d)"):format(number, number)
end
vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx!", false)
open("large.txt", lines)
vim.api.nvim_feedkeys("ggVj", "nx!", false)
local count = vim.fn.wordcount
local full_counts = 0
vim.fn.wordcount = function()
  full_counts = full_counts + 1
  return count()
end
out("large_count", shown())
out("full_counts", full_counts)
LUA
expect_fact "Every statusline extension belongs to an installed plugin" absent_extensions ""
expect_fact "The size of a selection is right" wrong_counts ""
expect_fact "So it is in a large file" large_count 68
expect_fact "Drawing the statusline does not read a large file for it" full_counts 0

# =============================================================================
# THEMES
# =============================================================================

if command -v jq &>/dev/null; then
  probe personal <<'LUA'
vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" })

-- What the theme says about the tab line, before any plugin adds to it.
local themed
vim.api.nvim_create_autocmd("ColorScheme", {
  callback = function()
    themed = {}
    for name, value in pairs(vim.api.nvim_get_hl(0, {})) do
      if vim.startswith(name, "BufferLine") then
        themed[name] = value
      end
    end
  end,
})
local function set_theme(name)
  vim.fn.mkdir(vim.env.XDG_CONFIG_HOME .. "/theme", "p")
  vim.fn.writefile(
    { "export MACOS_THEME=" .. name },
    vim.env.XDG_CONFIG_HOME .. "/theme/current-theme.sh"
  )
  require("ui").setup_theme()
end
local function changed_groups()
  local changed = {}
  for name, value in pairs(themed) do
    if not vim.deep_equal(vim.api.nvim_get_hl(0, { name = name }), value) then
      changed[#changed + 1] = name
    end
  end
  table.sort(changed)
  return table.concat(changed, " ")
end

local function luminance(color)
  local sum = 0
  for shift, weight in pairs({ [16] = 0.2126, [8] = 0.7152, [0] = 0.0722 }) do
    local part = bit.band(bit.rshift(color, shift), 255) / 255
    sum = sum + weight * (part <= 0.03928 and part / 12.92 or ((part + 0.055) / 1.055) ^ 2.4)
  end
  return sum
end
local function contrast(name)
  local group = vim.api.nvim_get_hl(0, { name = name, link = false })
  local a, b = luminance(group.fg), luminance(group.bg)
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05)
end

set_theme("tokyonight_night")
open("theme.lua", { "local a = 1" })
-- Long enough for a setup that is put off to the next tick or a little later.
vim.wait(150)
out("group_count", vim.tbl_count(themed) > 20)
out("groups_after_load", changed_groups())

local dim = {}
for _, variant in ipairs({ "night", "storm", "moon", "day" }) do
  set_theme("tokyonight_" .. variant)
  vim.wait(150)
  local ratio = contrast("lualine_b_normal")
  if ratio < 4.5 then
    dim[#dim + 1] = ("%s: %.2f"):format(variant, ratio)
  end
end
out("theme", vim.g.colors_name)
out("groups_after_switch", changed_groups())
out("dim_branch", table.concat(dim, ", "))
LUA

  expect_fact "The theme colours the tab line" group_count true
  expect_fact "Loading bufferline keeps the colours of the theme" groups_after_load ""
  expect_fact "The last theme is applied" theme tokyonight_day
  expect_fact "Switching the theme keeps the colours of the new theme" groups_after_switch ""
  expect_fact "The branch name can be read in every TokyoNight variant" dim_branch ""
else
  test_case "Tab line and statusline follow a generated theme"
  skip "jq is not installed; generate-theme.sh needs it"
fi

# =============================================================================
# KEY HINTS AND PLUGIN OPTIONS
# =============================================================================

probe personal <<'LUA'
vim.v.errmsg = ""
press("<Tab>")
out("first_tab_error", vim.v.errmsg)
out("cycle_command", vim.fn.exists(":BufferLineCycleNext"))
LUA
expect_fact "<Tab> works as the first key in an empty session" first_tab_error ""
expect_fact "bufferline's commands exist once its key was pressed" cycle_command 2

probe personal <<'LUA'
vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" })
-- which-key waits for this event, which only comes after the probe.
vim.api.nvim_exec_autocmds("VimEnter", {})
vim.wait(5000, function()
  return require("which-key.config").loaded
end, 5)
open("hints.txt", { "text" })
for mode, name in pairs({ n = "normal", x = "visual" }) do
  local keys = {}
  for _, map in ipairs(vim.api.nvim_get_keymap(mode)) do
    local prefix = map.lhs:match("^ (%l).")
    if prefix then
      keys[prefix] = (keys[prefix] or 0) + 1
    end
  end
  local tree = require("which-key.buf").get({ mode = mode, update = true }).tree
  local unnamed, named = {}, 0
  for prefix, count in pairs(keys) do
    local node = tree:find("<Space>" .. prefix)
    if node and node.mapping and node.mapping.group then
      named = named + 1
    elseif count > 1 then
      unnamed[#unnamed + 1] = prefix
    end
  end
  table.sort(unnamed)
  out("unnamed_" .. name, table.concat(unnamed, " "))
  out("named_" .. name, named > 0)
  out("yank_" .. name, tree:find("<Space>y").desc)
end

-- An option that a plugin does not know is ignored without a message. `dofile` gives the
-- defaults of the plugin before this configuration is merged into them.
local plugins = require("lazy.core.config").plugins
local function plugin_file(name, path)
  return dofile(plugins[name].dir .. "/lua/" .. path)
end
local which_key = plugin_file("which-key.nvim", "which-key/config.lua")
which_key.setup({})
local aerial = plugin_file("aerial.nvim", "aerial/config.lua")
aerial.setup({})
local defaults = {
  ["aerial.nvim"] = aerial,
  ["which-key.nvim"] = which_key.options,
  ["sniprun"] = plugin_file("sniprun", "sniprun.lua").config_values,
  ["typr"] = plugin_file("typr", "typr/state.lua").config,
}
-- Deeper tables hold attributes of highlight groups.
local unknown = {}
local function compare(path, options, known, nested)
  for key, value in pairs(options) do
    if type(key) == "string" then
      if known[key] == nil then
        unknown[#unknown + 1] = path .. "." .. key
      elseif
        not nested
        and type(value) == "table"
        and type(known[key]) == "table"
        and next(known[key])
      then
        compare(path .. "." .. key, value, known[key], true)
      end
    end
  end
end
for name, known in pairs(defaults) do
  local options = require("lazy.core.plugin").values(plugins[name], "opts", false)
  compare(name, options, known)
end
table.sort(unknown)
out("unknown_options", table.concat(unknown, " "))

local disabled = { "gzip", "netrwPlugin", "tarPlugin", "tutor", "zip", "zipPlugin" }
local sourced = {}
for _, script in ipairs(vim.fn.getscriptinfo({ name = vim.env.VIMRUNTIME .. "/plugin/" })) do
  local name = vim.fn.fnamemodify(script.name, ":t:r")
  if vim.list_contains(disabled, name) then
    sourced[#sourced + 1] = name
  end
end
out("sourced", table.concat(sourced, " "))
out("zip_autocmds", #vim.api.nvim_get_autocmds({ event = "BufReadCmd", pattern = "*.zip" }))

-- lazy.nvim says nothing about a name that matches no file, which happens when a new Neovim
-- renames a plugin. These two are the names of one plugin in different versions of Neovim.
local other_name = { zip = "zipPlugin", zipPlugin = "zip" }
local function is_runtime_plugin(name)
  return name and vim.fn.glob(vim.env.VIMRUNTIME .. "/plugin/" .. name .. ".*") ~= ""
end
local listed = require("lazy.core.config").options.performance.rtp.disabled_plugins
out("disabled_count", #listed > 0)
out("stale_names", table.concat(vim.tbl_filter(function(name)
  return not is_runtime_plugin(name) and not is_runtime_plugin(other_name[name])
end, listed), " "))
LUA
expect_fact "Every leader prefix has a name in Normal mode" unnamed_normal ""
expect_fact "Some prefix has a name in Normal mode" named_normal true
expect_fact "Every leader prefix has a name in Visual mode" unnamed_visual ""
expect_fact "Some prefix has a name in Visual mode" named_visual true
expect_fact "<leader>y is a prefix in Normal mode" yank_normal Yank
expect_fact "A key that is no prefix in Visual mode keeps its description" \
  yank_visual "Yank to clipboard"
expect_fact "Plugins know the options they are given" unknown_options ""
expect_fact "The archive, netrw and tutor plugins of Neovim are not loaded" sourced ""
expect_fact "Opening a zip file does not list what is in it" zip_autocmds 0
expect_fact "Some plugins of Neovim are disabled" disabled_count true
expect_fact "Every plugin that is disabled exists" stale_names ""

# gx opens the address under the cursor with the program of the operating system.
mkdir -p "$SANDBOX/openers"
for opener in open xdg-open; do
  print '#!/bin/sh\necho "${0##*/} $1" >>"$SANDBOX/opened"' >"$SANDBOX/openers/$opener"
  chmod +x "$SANDBOX/openers/$opener"
done
for system opener in Darwin open Linux xdg-open; do
  rm -f "$SANDBOX/opened"
  export PROBE_SYSTEM="$system"
  PATH="$SANDBOX/openers:$PATH" probe personal <<'LUA'
vim.uv.os_uname = function()
  return { sysname = vim.env.PROBE_SYSTEM }
end
local log = vim.env.SANDBOX .. "/opened"
local function opened(line)
  local before = vim.fn.filereadable(log) == 1 and #vim.fn.readfile(log) or 0
  open("links.lua", { line })
  press("gx")
  local lines = {}
  vim.wait(2000, function()
    lines = vim.fn.filereadable(log) == 1 and vim.fn.readfile(log) or {}
    return #lines > before
  end, 5)
  return lines[before + 1]
end
out("address", opened("https://example.com/page"))
out("plugin", opened('"tpope/vim-fugitive"'))
LUA
  expect_fact "gx opens an address on $system" address "$opener https://example.com/page"
  expect_fact "gx opens the page of a plugin on $system" \
    plugin "$opener https://github.com/tpope/vim-fugitive"
done
unset PROBE_SYSTEM

probe personal <<'LUA'
vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" })
open("main.c", { "int main(void) { return 0; }" })
out("loaded_for_c", is_loaded("vim-syntax-extra"))
open("grammar.y", { "%require \"3.0\"", "%%", "start: 'a' ;", "%%" })
vim.wait(1000, function()
  return vim.fn.hlexists("bisonOption") == 1
end, 5)
out("bison_syntax", vim.fn.hlexists("bisonOption"))

open("todo.lua", { "-- FIXME one", "-- MARK two", "-- TODO three" })
local todo = require("todo-comments.config")
vim.wait(5000, function()
  return todo.loaded
end, 5)
local blank = {}
for keyword, options in pairs(todo.options.keywords) do
  if vim.trim(options.icon) == "" then
    blank[#blank + 1] = keyword
  end
end
table.sort(blank)
out("blank_icons", table.concat(blank, " "))
out("fixme_keyword", todo.keywords.FIXME)
out("mark_keyword", todo.keywords.MARK)
local function highlight_of(line)
  local found = {}
  vim.wait(2000, function()
    found = vim.api.nvim_buf_get_extmarks(0, todo.ns, { line, 0 }, { line, -1 }, { details = true })
    return #found > 0
  end, 5)
  return found[1] and found[1][4].hl_group
end
out("fixme_highlight", highlight_of(0))
out("todo_highlight", highlight_of(2))
LUA
expect_fact "A C file does not load the lex and yacc syntax" loaded_for_c false
expect_fact "A Bison grammar gets it" bison_syntax 1
expect_fact "Every todo keyword has a visible icon" blank_icons ""
expect_fact "FIXME is a keyword of its own" fixme_keyword FIXME
expect_fact "MARK is a keyword" mark_keyword MARK
expect_fact "FIXME without a colon is highlighted" fixme_highlight TodoBgFIXME
expect_fact "TODO without a colon is highlighted" todo_highlight TodoBgTODO

probe personal <<'LUA'
local function rainbow_groups(name, lines)
  local buf = open(name, lines)
  local groups = {}
  vim.wait(300, function()
    for _, namespace in pairs(rawget(require("rainbow-delimiters.lib"), "nsids")) do
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, namespace, 0, -1, {})) do
        groups[#groups + 1] = mark[1]
      end
    end
    return #groups > 0
  end, 5)
  return #groups > 0
end
out("lua", rainbow_groups("nested.lua", { "print(f(g(1)))" }))
out("markdown", rainbow_groups("nested.md", { "a [link](target) (b (c))" }))
out("latex", rainbow_groups("nested.tex", { "\\textbf{a {b}}" }))
vim.v.errmsg = ""
out("no_parser", rainbow_groups("nested.conf", { "a (b (c))" }))
out("errmsg", vim.v.errmsg)
LUA
expect_fact "Nested brackets are coloured in Lua" lua true
expect_fact "They are not in Markdown" markdown false
expect_fact "They are not in LaTeX" latex false
expect_fact "A file type without a parser is left alone" no_parser false
expect_fact "Such a file causes no error" errmsg ""

# =============================================================================
# HIGHLIGHTING
# =============================================================================

probe personal <<'LUA'
-- A parser that has no highlights query: Neovim's own Lua parser under another name.
vim.treesitter.language.add("queryless", {
  path = vim.api.nvim_get_runtime_file("parser/lua.*", false)[1],
  symbol_name = "lua",
})
vim.treesitter.language.register("queryless", "make")
vim.cmd("syntax enable")

-- The first file takes another path than later ones: snacks.quickfile highlights it early.
for _, name in ipairs({ "first/Makefile", "second/Makefile" }) do
  local buf = open(name, { "all:", "\techo hi" })
  vim.wait(1000, function()
    return vim.bo[buf].syntax == "make"
  end, 5)
  local key = vim.fs.dirname(name)
  out(key .. "_filetype", vim.bo[buf].filetype)
  out(key .. "_treesitter", vim.treesitter.highlighter.active[buf] ~= nil)
  out(key .. "_syntax", vim.bo[buf].syntax)
end
local lua = open("b.lua", { "local a = 1" })
out("lua_treesitter", vim.treesitter.highlighter.active[lua] ~= nil)

-- One buffer before and after its file grows. The file has a hole, so that it takes no space.
-- A C buffer: the C parser comes with Neovim, but unlike for Lua, Neovim does not start treesitter
-- there itself.
local c = open("large.c", { "int a = 1;" })
out("small_treesitter", vim.treesitter.highlighter.active[c] ~= nil)
vim.treesitter.stop(c)
local file = assert(vim.uv.fs_open(vim.api.nvim_buf_get_name(c), "r+", 0))
assert(vim.uv.fs_ftruncate(file, 11 * 1024 * 1024))
vim.uv.fs_close(file)
vim.bo[c].filetype = "c"
out("large_treesitter", vim.treesitter.highlighter.active[c] ~= nil)
LUA

for order in first second; do
  expect_fact "The $order Makefile is recognized" ${order}_filetype make
  expect_fact "Treesitter leaves the $order file without a highlights query alone" \
    ${order}_treesitter false
  expect_fact "The $order such file keeps its regex highlighting" ${order}_syntax make
done
expect_fact "Treesitter highlights a language with a highlights query" lua_treesitter true
expect_fact "Treesitter highlights a small C file" small_treesitter true
expect_fact "Treesitter leaves a file of more than 10 MB alone" large_treesitter false

# VimTeX finds math and conceals macros with its own syntax rules. The first file and later ones
# take different paths here too.
probe personal <<'LUA'
local document = { "\\documentclass{article}", "\\begin{document}", "a $x^2$", "" }
for _, name in ipairs({ "first", "second" }) do
  local buf = open(name .. ".tex", document)
  vim.wait(300, function()
    return vim.treesitter.highlighter.active[buf] ~= nil
  end, 5)
  out(name .. "_treesitter", vim.treesitter.highlighter.active[buf] ~= nil)
  out(name .. "_syntax", vim.bo[buf].syntax)
  vim.api.nvim_win_set_cursor(0, { 3, 3 })
  out(name .. "_math", vim.fn["vimtex#syntax#in_mathzone"]())
  open(name .. ".lua", { "local a = 1" })
end
LUA

for order in first second; do
  expect_fact "Treesitter leaves the $order TeX buffer to VimTeX" ${order}_treesitter false
  expect_fact "The $order TeX buffer has VimTeX's syntax" ${order}_syntax tex
  expect_fact "VimTeX finds math in the $order TeX buffer" ${order}_math 1
done

# =============================================================================
# SESSIONS
# =============================================================================

# The dashboard restores the session of the directory, which Neovim saves when it ends.
for name in headless attached quit closed; do
  mkdir -p "$SANDBOX/projects/$name"
  print text >"$SANDBOX/projects/$name/notes.txt"
done
probe personal <<'LUA'
local function project(name)
  return vim.env.SANDBOX .. "/projects/" .. name
end
local function wait_for(path)
  return (vim.wait(20000, function()
    return vim.uv.fs_stat(path) ~= nil
  end, 5))
end
-- Starts Neovim on the file of a project.
local function start(name, options, ...)
  local setup = "luafile " .. vim.env.SANDBOX .. "/before.lua"
  local command = { vim.v.progpath, "-i", "NONE", "--cmd", setup, ... }
  table.insert(command, "notes.txt") -- last: Neovim ignores a file that comes before --headless
  return vim.fn.jobstart(command, vim.tbl_extend("error", options, { cwd = project(name) }))
end
local function session(name)
  return vim.fn.stdpath("state") .. "/sessions/" .. project(name):gsub("/", "%%") .. ".vim"
end

local job = start("headless", { stdin = "null" }, "--headless", "-c", "qall!")
out("headless_exit", vim.fn.jobwait({ job }, 20000)[1])
out("headless", vim.uv.fs_stat(session("headless")) ~= nil)

-- With a terminal the job is only the UI: the Neovim behind it may take a moment longer.
start("quit", { pty = true }, "-c", "qall!")
out("quit", wait_for(session("quit")))

-- Neovim can end without saving when the terminal closes while it still starts. It has started when
-- it waits for input after the last plugins were loaded.
local ready = "autocmd User VeryLazy autocmd SafeState * ++once call writefile([], 'ready')"
job = start("closed", { pty = true }, "-c", ready)
wait_for(project("closed") .. "/ready")
vim.fn.chanclose(job)
out("closed", wait_for(session("closed")))

job = start("attached", { rpc = true }, "--headless", "--embed")
vim.wait(20000, function()
  return vim.rpcrequest(job, "nvim_get_vvar", "vim_did_enter") == 1
end, 5)
vim.rpcrequest(job, "nvim_ui_attach", 80, 24, vim.empty_dict())
vim.rpcnotify(job, "nvim_command", "qall!")
out("attached", wait_for(session("attached")))
LUA

expect_fact "Neovim without a UI ends without an error" headless_exit 0
expect_fact "It leaves the session of the directory alone" headless false
expect_fact "Quitting saves the session" quit true
expect_fact "So does closing the terminal" closed true
expect_fact "So does quitting a server that got its UI after it started" attached true

# =============================================================================
# WORK PLUGINS
# =============================================================================

facts_about_work='
local config = require("lazy.core.config")
out("registered", config.plugins["acme-internal.nvim"] ~= nil)
out("codecompanion", vim.fn.exists(":CodeCompanionChat"))
out("telescope_registered", config.plugins["telescope.nvim"] ~= nil)
out("lockfile", vim.uv.fs_realpath(config.options.lockfile))
out("lockfile_seeded", vim.deep_equal(
  vim.fn.readfile(config.options.lockfile),
  vim.fn.readfile(vim.env.DOTFILES .. "/src/neovim/lazy-lock.json")
))
local errors = vim.tbl_filter(function(notification)
  return notification.level == vim.log.levels.ERROR
end, _G.notifications)
local messages = vim.tbl_map(function(notification)
  return notification.msg:match("broken on purpose") or notification.msg:gsub("\n", " ")
end, errors)
out("errors", table.concat(messages, "; "))
'

probe personal <<<"$facts_about_work"
expect_fact "A personal machine registers no work plugin" registered false
expect_fact "A personal machine keeps the tracked lockfile" \
  lockfile "${DOTFILES_DIR:A}/src/neovim/lazy-lock.json"
expect_fact "A personal machine reports no error" errors ""
expect_fact "A personal machine has CodeCompanion" codecompanion 2

probe work <<<"$facts_about_work"
expect_fact "A work machine registers the plugins of its company" registered true
expect_fact "A work machine keeps its lockfile out of the public repository" \
  lockfile "${XDG_STATE_HOME:A}/nvim/lazy-lock.json"
expect_fact "The work lockfile starts from the tracked pins" lockfile_seeded true
expect_fact "A work machine reports no error" errors ""
expect_fact "A work machine has no CodeCompanion" codecompanion 0

probe broken <<<"$facts_about_work"
expect_fact "A broken company plugin file is reported" errors "broken on purpose"
expect_fact "A broken company plugin file does not stop the other plugins" \
  telescope_registered true

# After every other case, because each of them starts Neovim on these plugins.
test_case "The installed plugins are only read"
assert_equals "$(cat "$MATCHER/version")" v1.0.0 && pass

cleanup_test
run_tests
