#!/usr/bin/env zsh
# What src/neovim/lsp.lua does: which servers a file type gets, their project root and settings,
# the mappings and capabilities a buffer ends up with, and how diagnostics are drawn.
#
# Each case runs lsp.lua in `nvim --clean` with the installed nvim-lspconfig, because its server
# configs merge with ours. Every server is replaced by one that runs inside Neovim, so no language
# server has to be installed. Only the ShellCheck and TOML cases start a real one, and skip
# without it. The case about references needs cursor events, so it drives lib/nvim_embed.lua.

source "${0:A:h:h}/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_embed.zsh"

if ! command -v nvim >/dev/null 2>&1; then
  print "SKIP: nvim is not installed"
  exit 77
fi

# Find the installed plugins before HOME moves into the sandbox.
export PLUGIN_ROOT=""
for candidate in \
  "${XDG_DATA_HOME:-$HOME/.local/share}/nvim/lazy" \
  "${REAL_HOME:-$HOME}/.local/share/nvim/lazy"; do
  if [[ -d "$candidate/nvim-lspconfig/lsp" ]]; then
    PLUGIN_ROOT="$candidate"
    break
  fi
done
if [[ -z "$PLUGIN_ROOT" ]]; then
  print "SKIP: nvim-lspconfig is not installed"
  exit 77
fi

SANDBOX="$(mktemp -d "${TEST_TMP_DIR:A}/nvim_lsp.XXXXXX")" || exit 1
trap 'rm -rf "$SANDBOX"' EXIT
export HOME="$SANDBOX/home"
export XDG_CONFIG_HOME="$HOME/.config" XDG_STATE_HOME="$HOME/.local/state"
export XDG_CACHE_HOME="$HOME/.cache" XDG_DATA_HOME="$HOME/.local/share"
mkdir -p "$HOME"

cat >"$SANDBOX/harness.lua" <<'LUA'
vim.g.dotfiles = vim.env.CASE_DIR -- a case can put a private override here
vim.o.swapfile = false
vim.opt.rtp:prepend(vim.env.PLUGIN_ROOT .. "/nvim-lspconfig")
vim.cmd.cd(vim.env.CASE_DIR)

mason_modules = {} -- which modules of Mason lsp.lua loads
for _, name in ipairs({ "mason", "mason-lspconfig", "mason-registry" }) do
  package.preload[name] = function()
    table.insert(mason_modules, name)
    return { setup = function() end }
  end
end
for _, name in ipairs({ "logging", "lsp" }) do
  package.preload[name] = function()
    return dofile(vim.env.DOTFILES_DIR .. "/src/neovim/" .. name .. ".lua")
  end
end

notifications = {}
vim.notify = function(message, level)
  if (level or 0) >= vim.log.levels.WARN then
    table.insert(notifications, message)
  end
end

-- $OVERRIDE is the body of the private lsp-override.lua. A machine that has one is a work
-- machine, where the early init has set this flag before any work configuration ran.
if vim.env.OVERRIDE then
  local lib = vim.env.CASE_DIR .. "/.dotfiles.private/lib"
  vim.fn.mkdir(lib, "p")
  vim.fn.writefile({ vim.env.OVERRIDE }, lib .. "/lsp-override.lua")
  vim.g.work_lsp_override = true
end

capabilities = {} -- server name -> the capabilities it announces
answers = {} -- method -> what every server answers
asked = {} -- method -> the parameters of the last request

function fake_server(name)
  return function()
    local closing = false
    local request_id = 0
    return {
      request = function(method, params, callback)
        request_id = request_id + 1
        asked[method] = params
        local result = answers[method] or vim.NIL
        if method == "initialize" then
          result = { capabilities = capabilities[name] or vim.empty_dict() }
        end
        vim.schedule(function()
          callback(nil, result)
        end)
        return true, request_id
      end,
      notify = function()
        return true
      end,
      is_closing = function()
        return closing
      end,
      terminate = function()
        closing = true
      end,
    }
  end
end

lsp = require("lsp")
lsp.setup()
for _, path in ipairs(vim.api.nvim_get_runtime_file("lsp/*.lua", true)) do
  local name = vim.fn.fnamemodify(path, ":t:r")
  if vim.lsp.is_enabled(name) then
    vim.lsp.config(name, { cmd = fake_server(name) })
  end
end

function client_names()
  local names = {}
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = 0 })) do
    if client.initialized then
      table.insert(names, client.name)
    end
  end
  table.sort(names)
  return names
end

-- Edit a file and wait until `server` has attached to it.
function open(file, server)
  vim.cmd("silent edit " .. file)
  local attached = vim.wait(4000, function()
    return vim.tbl_contains(client_names(), server)
  end, 10)
  if not attached then
    error(server .. " did not attach to " .. file, 0)
  end
  vim.wait(20) -- lets callbacks that the attach scheduled run
  return vim.lsp.get_clients({ bufnr = 0, name = server })[1]
end

function desc(lhs)
  local map = vim.fn.maparg(lhs, "n", false, true)
  return map.buffer == 1 and map.desc or "none"
end

function write(file, lines)
  vim.fn.mkdir(vim.fs.dirname(file), "p")
  vim.fn.writefile(lines or {}, file)
end

-- Report diagnostics for the current buffer, each { line, severity, message }.
function diagnose(source, items)
  local diagnostics = {}
  for _, item in ipairs(items) do
    table.insert(diagnostics, {
      lnum = item[1] - 1,
      col = 0,
      severity = vim.diagnostic.severity[item[2]],
      message = item[3],
    })
  end
  local bufnr = vim.api.nvim_get_current_buf()
  vim.diagnostic.set(vim.api.nvim_create_namespace(source), bufnr, diagnostics)
end

-- The text drawn at the end of lines, as "line:text", in line order.
function drawn()
  local texts = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, -1, 0, -1, { details = true })) do
    if mark[4].virt_text then
      local text = ""
      for _, chunk in ipairs(mark[4].virt_text) do
        text = text .. chunk[1]
      end
      table.insert(texts, (mark[2] + 1) .. ":" .. vim.trim(text):gsub("^● ", ""))
    end
  end
  return texts
end

local ok, result = pcall(dofile, vim.env.CASE_DIR .. "/case.lua")
vim.fn.writefile({ (ok and "" or "error: ") .. tostring(result) }, vim.env.CASE_DIR .. "/result")
vim.cmd("qa!")
LUA

# Run the Lua chunk on stdin in a fresh Neovim. $REPLY is what it returns, or its error.
# PROBE_LIMIT is the time in seconds that Neovim gets, 20 without it. A case with a real server
# sets one that is longer than all its waits, so that it can still say what it was waiting for.
probe() {
  local case_dir limit="${PROBE_LIMIT:-20}"
  case_dir="$(mktemp -d "$SANDBOX/case.XXXXXX")" || return 1
  cat >"$case_dir/case.lua"
  CASE_DIR="$case_dir" timeout "$limit" nvim --clean --headless -i NONE \
    -c "luafile $SANDBOX/harness.lua" >"$case_dir/output" 2>&1 </dev/null
  (( $? == 124 )) && print "Neovim was stopped after $limit seconds" >>"$case_dir/output"
  REPLY="$(cat "$case_dir/result" 2>/dev/null || cat "$case_dir/output")"
}

# plugins.lua loads Mason after startup, where it does not hold up the first screen.
test_setup_does_not_load_mason() {
  probe <<'LUA'
return table.concat(mason_modules, " ")
LUA
  assert_equals "$REPLY" "" "Mason modules that setup() loads"
}

# Xcode brings sourcekit, and solargraph comes from the gems of the project's Ruby.
test_mason_installs_every_other_server_that_is_enabled() {
  probe <<'LUA'
local wanted = { solargraph = true, sourcekit = vim.lsp.is_enabled("sourcekit") or nil }
for _, name in ipairs(lsp.mason_servers) do
  wanted[name] = true
end
local wrong = {}
for _, path in ipairs(vim.api.nvim_get_runtime_file("lsp/*.lua", true)) do
  local name = vim.fn.fnamemodify(path, ":t:r")
  if vim.lsp.is_enabled(name) ~= (wanted[name] or false) then
    table.insert(wrong, name)
  end
  wanted[name] = nil
end
return ("wrong: %s, unknown: %s"):format(
  table.concat(wrong, " "), table.concat(vim.tbl_keys(wanted), " "))
LUA
  assert_equals "$REPLY" "wrong: , unknown: "
}

# nvim-lspconfig gives the first four an on_attach of their own; lua_ls has none.
test_every_server_gets_the_mappings() {
  probe <<'LUA'
local result = {}
for _, case in ipairs({
  { "a.py", "pyright" }, { "a.c", "clangd" }, { "a.tex", "texlab" }, { "a.ts", "ts_ls" },
  { "a.lua", "lua_ls" },
}) do
  open(case[1], case[2])
  local missing = {}
  for _, lhs in ipairs({ "gd", "gD", "gr", "gi", "gl", "<F2>", "<F4>", "[d", "]d" }) do
    if not vim.startswith(desc(lhs), "[LSP]") then
      table.insert(missing, lhs)
    end
  end
  table.insert(result, case[2] .. ":" .. table.concat(missing, " "))
end
return table.concat(result, ",")
LUA
  assert_equals "$REPLY" "pyright:,clangd:,texlab:,ts_ls:,lua_ls:" "Missing mappings per server"
}

test_the_commands_of_nvim_lspconfig_stay() {
  probe <<'LUA'
open("a.py", "pyright")
return vim.fn.exists(":LspPyrightOrganizeImports")
LUA
  assert_equals "$REPLY" "2"
}

test_hover_mapping_leaves_the_package_docs_of_vimtex_alone() {
  probe <<'LUA'
vim.api.nvim_create_autocmd("FileType", {
  pattern = { "tex", "python" },
  callback = function(args)
    vim.keymap.set("n", "K", "<Nop>", { buffer = args.buf, desc = "from ftplugin" })
  end,
})
vim.g.tex_flavor = "latex"
open("a.tex", "texlab")
local tex = desc("K")
open("a.py", "pyright")
return tex .. ", " .. desc("K")
LUA
  assert_equals "$REPLY" "from ftplugin, [LSP] Hover documentation"
}

test_semantic_tokens_are_off_for_marksman_only() {
  probe <<'LUA'
local tokens = {
  semanticTokensProvider = { full = true, legend = { tokenTypes = {}, tokenModifiers = {} } },
}
capabilities = { clangd = tokens, marksman = tokens }
local clangd = open("a.c", "clangd").server_capabilities.semanticTokensProvider
local marksman = open("a.md", "marksman").server_capabilities.semanticTokensProvider
return ("clangd=%s marksman=%s"):format(clangd ~= nil, marksman ~= nil)
LUA
  assert_equals "$REPLY" "clangd=true marksman=false"
}

test_inlay_hints_are_off_until_they_are_turned_on() {
  probe <<'LUA'
capabilities = { clangd = { inlayHintProvider = true }, lua_ls = { inlayHintProvider = true } }
open("a.c", "clangd")
local before = vim.lsp.inlay_hint.is_enabled({ bufnr = 0 })
vim.lsp.inlay_hint.enable(true)
open("a.lua", "lua_ls")
return ("before=%s after=%s"):format(before, vim.lsp.inlay_hint.is_enabled({ bufnr = 0 }))
LUA
  assert_equals "$REPLY" "before=false after=true"
}

# Many servers only format whole files and have no answer for a few lines, so Neovim has to wrap
# those itself.
test_gq_wraps_lines_when_the_server_formats_whole_files_only() {
  probe <<'LUA'
local whole_files = { documentFormattingProvider = true }
capabilities = { gopls = whole_files, texlab = whole_files }
vim.g.tex_flavor = "latex"
local result = {}
for _, case in ipairs({
  { "a.go", "gopls", "// one two three four" }, { "a.tex", "texlab", "one two three four" },
}) do
  write(case[1], { case[3], "", "end" })
  open(case[1], case[2])
  vim.bo.textwidth = 13
  vim.cmd("normal! gqq")
  table.insert(result, table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "|"))
end
return table.concat(result, ", ")
LUA
  assert_equals "$REPLY" "// one two|// three four||end, one two three|four||end"
}

# Wrapping a whole file would join its lines of code.
test_gq_over_the_whole_file_leaves_the_formatting_to_the_server() {
  probe <<'LUA'
if vim.fn.has("nvim-0.13") == 0 then
  return "older"
end
capabilities = { gopls = { documentFormattingProvider = true } }
answers["textDocument/formatting"] = {
  {
    range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 3 } },
    newText = "server",
  },
}
write("a.go", { "one", "two" })
open("a.go", "gopls")
vim.cmd("normal! gggqG")
return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "|")
LUA
  if [[ "$REPLY" == older ]]; then
    skip "Neovim before 0.13 does not send whole files to the server"
    return 0
  fi
  assert_equals "$REPLY" "server|two"
}

test_gq_sends_lines_to_a_server_that_formats_ranges() {
  probe <<'LUA'
capabilities = {
  cssls = { documentFormattingProvider = true, documentRangeFormattingProvider = true },
  emmet_ls = { documentFormattingProvider = true },
}
answers["textDocument/rangeFormatting"] = {
  {
    range = { start = { line = 1, character = 0 }, ["end"] = { line = 1, character = 3 } },
    newText = "server",
  },
}
write("a.css", { "one", "two", "three" })
open("a.css", "cssls")
open("a.css", "emmet_ls")
vim.cmd("normal! 2Ggqq")
local range = asked["textDocument/rangeFormatting"].range
return ("lines %d to %d: %s"):format(
  range.start.line + 1,
  range["end"].line + 1,
  table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "|")
)
LUA
  assert_equals "$REPLY" "lines 2 to 2: one|server|three"
}

test_gq_wraps_the_whole_file_once_the_server_is_gone() {
  probe <<'LUA'
capabilities = { texlab = { documentFormattingProvider = true } }
vim.g.tex_flavor = "latex"
write("a.tex", { "one", "two" })
local client = open("a.tex", "texlab")
vim.bo.textwidth = 13
vim.lsp.buf_detach_client(0, client.id)
vim.cmd("normal! gggqG")
return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "|")
LUA
  assert_equals "$REPLY" "one two"
}

# Snacks.words asks for the references of the word under the cursor. A second source would double
# the requests, and one that clears on every move would make the highlights flicker.
test_references_are_requested_once_and_stay_while_the_cursor_is_on_the_word() {
  if [[ ! -d "$PLUGIN_ROOT/snacks.nvim" ]]; then
    skip "snacks.nvim is not installed"
    return 0
  fi
  # The cursor events need the main loop and a UI, which the probe does not have. CursorHold comes
  # later than the pause that Snacks.words waits for, so once it fires both have had their turn.
  local out
  out="$(
    unset NVIM NVIM_APPNAME
    export NVIM_TEST_DATA="${PLUGIN_ROOT:h}" TEST_TMP_DIR="$SANDBOX"
    nvim_embed_run <<'LUA'
local child = embed.start({ "nvim-lspconfig", "snacks.nvim" })
child.lua([[
  vim.o.updatetime = 500
  vim.g.dotfiles = vim.env.HOME .. "/no-private-overrides"
  vim.cmd.edit(vim.env.HOME .. "/plain.txt") -- without a file Snacks opens its dashboard
  require("plugins.snacks").setup()
  dofile(vim.env.DOTFILES_DIR .. "/src/neovim/lsp.lua").setup()

  -- A server that finds the whole word under the cursor, and counts how often it is asked.
  _G.requests = {}
  local function references(position)
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    local function words(row)
      return vim.iter(lines[row]:gmatch("()(%w+)()")):map(function(from, word, to)
        local first = { line = row - 1, character = from - 1 }
        local last = { line = row - 1, character = to - 1 }
        return { word = word, range = { start = first, ["end"] = last } }
      end)
    end
    local current = words(position.line + 1):find(function(item)
      local range = item.range
      return range.start.character <= position.character
        and position.character < range["end"].character
    end)
    if not current then
      return {}
    end
    _G.requests[current.word] = (_G.requests[current.word] or 0) + 1
    local found = {}
    for row = 1, #lines do
      vim.list_extend(found, words(row):filter(function(item)
        return item.word == current.word
      end):totable())
    end
    return found
  end
  vim.lsp.config("lua_ls", {
    cmd = function()
      return {
        request = function(method, params, callback)
          local result = vim.NIL
          if method == "initialize" then
            result = { capabilities = { documentHighlightProvider = true } }
          elseif method == "textDocument/documentHighlight" then
            result = references(params.position)
          end
          vim.schedule(function()
            callback(nil, result)
          end)
          return true, 1
        end,
        notify = function()
          return true
        end,
        is_closing = function()
          return false
        end,
        terminate = function() end,
      }
    end,
  })
  local file = vim.env.HOME .. "/references.lua"
  vim.fn.writefile({ "local alpha = 1", "local beta = alpha" }, file)
  vim.cmd.edit(file)

  -- The highlighted text, in the order of the buffer
  function _G.highlighted()
    local texts = {}
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, -1, 0, -1, { details = true })) do
      if (mark[4].hl_group or ""):find("^LspReference") then
        local row, from, to = mark[2], mark[3], mark[4].end_col
        table.insert(texts, vim.api.nvim_buf_get_text(0, row, from, row, to, {})[1])
      end
    end
    return table.concat(texts, " ")
  end
]])
child.wait_for("#vim.lsp.get_clients({ bufnr = 0, name = 'lua_ls' }) == 1")
child.wait_for("vim.lsp.get_clients({ bufnr = 0, name = 'lua_ls' })[1].initialized")
-- Defined after the attach, so they run after the autocommands of the config.
child.lua([[
  vim.api.nvim_create_autocmd("CursorMoved", {
    callback = function()
      _G.after_move = highlighted()
    end,
  })
  vim.api.nvim_create_autocmd("CursorHold", {
    callback = function()
      _G.rested = true
    end,
  })
]])
local function move(keys, word)
  child.lua("_G.rested = false")
  child.keys(keys)
  child.wait_for(("rested and vim.startswith(highlighted(), '%s')"):format(word))
end
move("l", "local")
move("w", "alpha")
print("requests=" .. child.lua("return requests.alpha"))
print("highlighted=" .. child.lua("return highlighted()"))
move("l", "alpha")
print("requests after a move inside the word=" .. child.lua("return requests.alpha"))
print("highlighted right after that move=" .. child.lua("return after_move"))
child.stop()
LUA
)"
  assert_equals "$out" "requests=1
highlighted=alpha alpha
requests after a move inside the word=1
highlighted right after that move=alpha alpha"
}

# Plugins run clients of their own, in buffers whose mappings they own too.
test_a_client_started_by_a_plugin_gets_no_mappings() {
  probe <<'LUA'
vim.cmd("enew")
vim.keymap.set("n", "gd", "<Nop>", { buffer = true, desc = "from plugin" })
vim.lsp.start({ name = "plugin-client", cmd = fake_server("plugin-client") })
if not vim.wait(4000, function()
  return vim.tbl_contains(client_names(), "plugin-client")
end, 10) then
  return "did not attach"
end
return desc("gd") .. ", " .. desc("gr")
LUA
  assert_equals "$REPLY" "from plugin, none"
}

# emmet_ls answers any word with a tag of that name, which Enter would then accept.
test_emmet_attaches_to_markup_and_styles_only() {
  probe <<'LUA'
local result = {}
for _, case in ipairs({
  { "a.html", "html" }, { "a.css", "cssls" }, { "a.jsx", "ts_ls" }, { "a.tsx", "ts_ls" },
  { "a.ts", "ts_ls" }, { "a.js", "ts_ls" }, { "a.xml", "lemminx" },
}) do
  open(case[1], case[2])
  local emmet = vim.wait(200, function()
    return vim.tbl_contains(client_names(), "emmet_ls")
  end, 10)
  table.insert(result, vim.fn.fnamemodify(case[1], ":e") .. "=" .. (emmet and "yes" or "no"))
end
return table.concat(result, " ")
LUA
  assert_equals "$REPLY" "html=yes css=yes jsx=yes tsx=yes ts=no js=no xml=no"
}

# Core maps grn, gra, grr and others, so without nowait gr would wait for 'timeoutlen'.
test_find_references_does_not_wait_for_a_longer_mapping() {
  probe <<'LUA'
assert(vim.fn.maparg("grn", "n", false, true).callback, "Neovim does not map grn")
open("a.lua", "lua_ls")
local map = vim.fn.maparg("gr", "n", false, true)
return ("buffer=%d nowait=%d %s"):format(map.buffer, map.nowait, map.desc)
LUA
  assert_equals "$REPLY" "buffer=1 nowait=1 [LSP] Find references"
}

test_diagnostic_jumps_open_a_float_without_a_deprecation() {
  probe <<'LUA'
local deprecated = {}
vim.deprecate = function(name)
  if name:find("float", 1, true) then
    table.insert(deprecated, name)
  end
end
write("a.lua", { "one", "two", "three" })
open("a.lua", "lua_ls")
diagnose("source", { { 1, "ERROR", "first" }, { 3, "ERROR", "last" } })

local result = {}
for _, keys in ipairs({ "]d", "[d" }) do
  vim.api.nvim_feedkeys(keys, "xt", false)
  local float
  vim.wait(2000, function()
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_config(win).relative ~= "" then
        float = win
      end
    end
    return float ~= nil
  end, 5)
  local text = "no float"
  if float then
    text = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(float), 0, 1, false)[1]
    vim.api.nvim_win_close(float, true)
  end
  table.insert(result, ("%s line %d: %s"):format(keys, vim.fn.line("."), text))
end
return table.concat(result, ", ") .. "; deprecated: " .. table.concat(deprecated, " ")
LUA
  assert_equals "$REPLY" "]d line 3: last, [d line 1: first; deprecated: "
}

test_every_severity_has_a_visible_sign() {
  probe <<'LUA'
write("a.txt", { "one", "two", "three", "four" })
vim.cmd("edit a.txt")
diagnose("source", {
  { 1, "ERROR", "e" }, { 2, "WARN", "w" }, { 3, "INFO", "i" }, { 4, "HINT", "h" },
})
local visible = {}
for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, -1, 0, -1, { details = true })) do
  if vim.trim(mark[4].sign_text or "") ~= "" then
    visible[mark[2] + 1] = true
  end
end
return table.concat(vim.tbl_keys(visible), " ")
LUA
  assert_equals "$REPLY" "1 2 3 4" "Lines with a visible sign"
}

test_diagnostic_text_follows_the_diagnostics_toggle() {
  probe <<'LUA'
write("a.lua", { "one", "two" })
vim.cmd("edit a.lua")
diagnose("source", { { 1, "ERROR", "first" }, { 2, "WARN", "second" } })
local on = #drawn()
vim.diagnostic.enable(false)
local off = #drawn()
vim.diagnostic.enable(true)
local again = #drawn()
vim.diagnostic.hide()
return ("on=%d off=%d again=%d hidden=%d"):format(on, off, again, #drawn())
LUA
  assert_equals "$REPLY" "on=2 off=0 again=2 hidden=0"
}

test_diagnostic_text_waits_for_the_end_of_insert_mode() {
  probe <<'LUA'
write("a.lua", { "one" })
vim.cmd("edit a.lua")
local typing
vim.keymap.set("i", "<F9>", function()
  diagnose("source", { { 1, "ERROR", "first" } })
  typing = vim.api.nvim_get_mode().mode .. #drawn()
end)
vim.api.nvim_feedkeys(vim.keycode("i<F9><Esc>"), "xt", false)
return ("typing=%s after=%d"):format(typing, #drawn())
LUA
  assert_equals "$REPLY" "typing=i0 after=1"
}

test_diagnostic_text_shows_the_worst_of_all_sources_per_line() {
  probe <<'LUA'
write("a.lua", { "one", "two" })
vim.cmd("edit a.lua")
diagnose("first", { { 1, "WARN", "warning" }, { 1, "HINT", "hint" }, { 2, "INFO", "info" } })
diagnose("second", { { 1, "ERROR", "error" } })
local both = table.concat(drawn(), ",")
vim.diagnostic.reset(vim.api.nvim_create_namespace("second"), 0)
local one = table.concat(drawn(), ",")
vim.diagnostic.reset()
return both .. " | " .. one .. " | " .. table.concat(drawn(), ",")
LUA
  assert_equals "$REPLY" "1:error,2:info | 1:warning,2:info | "
}

test_diagnostic_text_is_one_line_of_whole_characters() {
  probe <<'LUA'
write("a.lua", { "one", "two", "three" })
vim.cmd("edit a.lua")
diagnose("source", {
  { 1, "ERROR", "boom\n  second line" },
  { 2, "ERROR", ("é"):rep(81) },
  { 3, "ERROR", ("é"):rep(80) },
})
local texts = drawn()
assert(texts[2] == "2:" .. ("é"):rep(77) .. "...", texts[2])
assert(texts[3] == "3:" .. ("é"):rep(80), texts[3])
return texts[1]
LUA
  assert_equals "$REPLY" "1:boom"
}

test_prose_gets_text_for_warnings_and_errors_only() {
  probe <<'LUA'
write("a.md", { "one", "two", "three" })
vim.cmd("edit a.md")
vim.bo.filetype = "markdown"
diagnose("source", { { 1, "HINT", "hint" }, { 2, "INFO", "info" }, { 3, "WARN", "warning" } })
return table.concat(drawn(), ",")
LUA
  assert_equals "$REPLY" "3:warning"
}

# The home directory can hold a link to the global pyproject.toml that an older setup made, and it
# holds one to the global .clang-format.
test_pyright_root_is_the_python_project() {
  probe <<'LUA'
local home = vim.uv.fs_realpath(vim.env.HOME)
local function root(file)
  write(file)
  local dir = open(file, "pyright").root_dir
  return dir == nil and "none" or vim.fs.relpath(home, dir)
end
vim.cmd.cd(home)
write("pyproject.toml")
write("uv/pyproject.toml")
vim.fn.mkdir("mono/.git", "p")
write("mono/service/pyproject.toml")
vim.fn.mkdir("configured/.git", "p")
write("configured/pyrightconfig.json")
write("configured/service/pyproject.toml")
return table.concat({
  root("uv/pkg/m.py"),
  root("mono/service/pkg/m.py"),
  root("mono/tools/m.py"),
  root("configured/service/m.py"),
  root("loose/m.py"),
}, " ")
LUA
  assert_equals "$REPLY" "uv mono/service mono configured none"
}

test_clangd_root_is_the_project_and_not_a_parent_with_a_format_file() {
  probe <<'LUA'
vim.cmd.cd(vim.uv.fs_realpath(vim.env.HOME))
write(".clang-format")
vim.fn.mkdir("c/repo/.git", "p")
write("c/repo/compile_commands.json")
write("c/repo/src/a.c")
vim.fn.mkdir("c/plain/.git", "p")
write("c/plain/a.c")
write("c/tidy/.clang-tidy")
write("c/tidy/src/a.c")
local result = {}
for _, file in ipairs({ "c/repo/src/a.c", "c/plain/a.c", "c/tidy/src/a.c" }) do
  local dir = open(file, "clangd").root_dir or "none"
  table.insert(result, vim.fs.basename(dir))
end
return table.concat(result, " ")
LUA
  assert_equals "$REPLY" "repo plain tidy"
}

test_lua_ls_indexes_the_neovim_runtime_but_no_plugins() {
  probe <<'LUA'
local lua = open("a.lua", "lua_ls").settings.Lua
local runtime, plugins = false, 0
for _, dir in ipairs(lua.workspace.library) do
  runtime = runtime or dir == vim.env.VIMRUNTIME
  plugins = plugins + (vim.startswith(dir, vim.env.PLUGIN_ROOT) and 1 or 0)
end
return ("runtime=%s plugins=%d total<=3=%s version=%s"):format(
  runtime, plugins, #lua.workspace.library <= 3, (lua.runtime or {}).version
)
LUA
  assert_equals "$REPLY" "runtime=true plugins=0 total<=3=true version=LuaJIT"
}

# The JSON server reads a list of { fileMatch, url }; the map of yamlls is ignored.
test_json_schemas_have_the_shape_the_server_reads() {
  probe <<'LUA'
local schemas = open("package.json", "jsonls").settings.json.schemas
assert(vim.islist(schemas), "schemas is not a list")
local names = {}
for _, schema in ipairs(schemas) do
  assert(vim.startswith(schema.url, "https://"), vim.inspect(schema))
  assert(vim.islist(schema.fileMatch), vim.inspect(schema))
  vim.list_extend(names, schema.fileMatch)
end
return table.concat(names, " ")
LUA
  assert_equals "$REPLY" "package.json tsconfig*.json .eslintrc .eslintrc.json"
}

# ShellCheck does not support zsh and reports SC1071 for its shebang.
test_shellcheck_reports_on_bash_but_not_on_the_zsh_shebang() {
  local mason_bin="${PLUGIN_ROOT:h}/mason/bin"
  if ! PATH="$PATH:$mason_bin" command -v bash-language-server >/dev/null \
    || ! PATH="$PATH:$mason_bin" command -v shellcheck >/dev/null; then
    skip "bash-language-server or shellcheck is not installed"
    return 0
  fi
  PATH="$PATH:$mason_bin" PROBE_LIMIT=45 probe <<'LUA'
local published = {}
local handler = vim.lsp.handlers["textDocument/publishDiagnostics"]
vim.lsp.handlers["textDocument/publishDiagnostics"] = function(err, result, ctx)
  published[vim.fs.basename(result.uri)] = result.diagnostics
  return handler(err, result, ctx)
end
vim.lsp.config("bashls", { cmd = { "bash-language-server", "start" } })
write("a.sh", { "#!/bin/bash", "echo $1" })
write("a.zsh", { "#!/usr/bin/env zsh", "echo $1" })
local result = {}
for _, file in ipairs({ "a.sh", "a.zsh" }) do
  vim.cmd("edit " .. file)
  assert(vim.wait(20000, function()
    return published[file] ~= nil
  end, 20), "no diagnostics were published for " .. file)
  local codes = {}
  for _, diagnostic in ipairs(published[file]) do
    table.insert(codes, tostring(diagnostic.code))
  end
  table.insert(result, file .. ": " .. table.concat(codes, " "))
end
return table.concat(result, ", ")
LUA
  assert_equals "$REPLY" "a.sh: SC2086, a.zsh: "
}

# A TOML server for the two cases below: the real one, found on PATH or where Mason installs it.
require_taplo() {
  if ! command -v taplo >/dev/null && [[ ! -x "${PLUGIN_ROOT:h}/mason/bin/taplo" ]]; then
    skip "taplo is not installed"
    return 1
  fi
}

# $1 is Lua that returns the TOML file to open, and whether a diagnostic is expected in it. $REPLY
# lists its diagnostics.
#
# When it starts, before it has any settings, taplo downloads a catalog of schemas and answers
# nothing until that has ended. The proxy is a closed port, so the download fails at once.
probe_taplo() {
  PATH="$PATH:${PLUGIN_ROOT:h}/mason/bin" PREPARE="$1" PROBE_LIMIT=45 \
    https_proxy=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9 probe <<'LUA'
-- taplo checks the syntax, the keys and the schema of a file. It publishes the result of each
-- check, and stops at the first one that finds something.
local published, found = 0, false
local handler = vim.lsp.handlers["textDocument/publishDiagnostics"]
vim.lsp.handlers["textDocument/publishDiagnostics"] = function(err, result, ctx)
  published = published + 1
  found = found or #result.diagnostics > 0
  return handler(err, result, ctx)
end
vim.lsp.config("taplo", { cmd = { "taplo", "lsp", "stdio" } })
local file, expected = assert(loadstring(vim.env.PREPARE))()
vim.cmd("edit " .. file)
if not vim.wait(30000, function()
  return found or (not expected and published >= 3)
end, 20) then
  return ("attached: %s, checks without a result: %d"):format(
    table.concat(client_names(), " "), published)
end
local result = {}
for _, diagnostic in ipairs(vim.diagnostic.get(0)) do
  table.insert(result, (diagnostic.lnum + 1) .. ":" .. diagnostic.message)
end
return table.concat(result, ", ")
LUA
}

# taplo calls every file excluded that is not below the root it was given.
test_a_toml_file_outside_a_repository_has_no_diagnostics() {
  require_taplo || return 0
  probe_taplo 'write("a.toml", { "a = 1" }) return "a.toml", false'
  assert_equals "$REPLY" ""
}

# taplo reports nothing about a file while it downloads a catalog, which can take 10 seconds.
test_taplo_is_told_to_use_no_schema_catalog() {
  probe <<'LUA'
local settings = open("a.toml", "taplo").settings
return vim.json.encode(settings.evenBetterToml.schema.catalogs)
LUA
  assert_equals "$REPLY" "[]"
}

# The schemas are replaced by a local one, because the real ones would have to be downloaded.
test_cargo_and_pyproject_files_are_checked_against_a_schema() {
  require_taplo || return 0
  local file
  for file in Cargo.toml pyproject.toml; do
    FILE="$file" probe_taplo '
      vim.fn.mkdir("repo/.git", "p")
      write("schema.json", { vim.json.encode({
        type = "object", properties = { name = { type = "string" } },
      }) })
      local settings = vim.lsp.config.taplo.settings or {}
      local schema = vim.tbl_get(settings, "evenBetterToml", "schema") or {}
      for pattern, url in pairs(schema.associations or {}) do
        assert(vim.startswith(url, "https://"), url)
        schema.associations[pattern] = vim.uri_from_fname(vim.fn.getcwd() .. "/schema.json")
      end
      vim.lsp.config("taplo", { settings = settings })
      write("repo/" .. vim.env.FILE, { "", "name = 5" })
      return "repo/" .. vim.env.FILE, true'
    assert_contains "$REPLY" "2:5 is not of type" "Diagnostics of $file" || return
  done
}

# clangd serves Objective-C as well, and two servers would list every result twice.
test_objective_c_has_one_server_and_swift_its_own() {
  if [[ "$OSTYPE" != darwin* ]]; then
    skip "sourcekit is only configured on macOS"
    return 0
  fi
  probe <<'LUA'
vim.fn.mkdir("app/App.xcodeproj", "p")
write("app/Sources/a.swift")
local result = {}
for _, file in ipairs({ "a.m", "a.mm" }) do
  write(file, { "#import <Foundation/Foundation.h>" })
  open(file, "clangd")
  vim.wait(200, function()
    return #client_names() > 1
  end, 10)
  table.insert(result, file .. "=" .. table.concat(client_names(), "+"))
end
local root = open("app/Sources/a.swift", "sourcekit").root_dir
table.insert(result, "swift root=" .. vim.fs.basename(root or "none"))
return table.concat(result, " ")
LUA
  assert_equals "$REPLY" "a.m=clangd a.mm=clangd swift root=app"
}

# Prints "clangd=<enabled> flag=<work_lsp_override>; <warnings>" for a work machine whose
# lsp-override.lua is $1. plugins.lua leaves Mason out on a machine that keeps the flag.
probe_override() {
  OVERRIDE="$1" probe <<'LUA'
local warnings = {}
for _, message in ipairs(notifications) do
  -- Drop the path and line that Lua puts before an error message
  table.insert(warnings, (message:gsub("%S+:%d+: ", "")))
end
return ("clangd=%s flag=%s; %s"):format(
  vim.lsp.is_enabled("clangd"),
  vim.g.work_lsp_override,
  table.concat(warnings, ", ")
)
LUA
}

test_a_work_config_that_takes_over_leaves_out_the_standard_servers() {
  probe_override 'return { setup = function() return true end }'
  assert_equals "$REPLY" "clangd=false flag=true; "
}

test_the_standard_servers_start_when_the_work_config_declines() {
  probe_override 'return { setup = function() return nil end }'
  assert_equals "$REPLY" "clangd=true flag=nil; "
}

test_the_standard_servers_start_when_the_work_config_fails() {
  probe_override 'return { setup = function() error("boom") end }'
  assert_equals "$REPLY" "clangd=true flag=nil; LSP override error: boom"
}

test_the_standard_servers_start_when_the_work_config_does_not_load() {
  probe_override 'error("boom")'
  assert_equals "$REPLY" "clangd=true flag=nil; Failed to load override: boom"
}

run_test_functions
run_tests
