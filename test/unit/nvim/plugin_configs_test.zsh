#!/usr/bin/env zsh
# What the plugins show when their keys are typed into the complete config: pickers, lists,
# terminals, git windows, and the keys that close buffers. Also that Neovim can read every Lua
# file of the config, which needs no plugins.
#
# keymaps_lazy_plugins_test.zsh covers the keys of plugins that are not loaded yet, and the files
# in test/functional/ the settings of single plugins.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_sandbox.zsh"
source "$TEST_DIR/lib/nvim_full.zsh"

nvim_sandbox_init || exit $?
trap 'nvim_sandbox_cleanup; nvim_full_cleanup' EXIT

describe "Neovim plugins and their keys"

# =============================================================================
# WITHOUT PLUGINS
# =============================================================================

# Neovim runs LuaJIT. luac and stylua also accept the syntax of later Lua versions.
test_case "Neovim can read every Lua file of the config"
nvim_sandbox_driver <<'LUA' && pass
local files = vim.fs.find(function(name)
  return vim.endswith(name, ".lua")
end, { path = vim.env.DOTFILES_DIR .. "/src/neovim", type = "file", limit = math.huge })
assert(#files > 40, "only " .. #files .. " files were found")
local errors = {}
for _, file in ipairs(files) do
  local _, err = loadfile(file)
  table.insert(errors, err)
end
assert(#errors == 0, table.concat(errors, "\n"))
LUA

# =============================================================================
# WITH EVERY PLUGIN
# =============================================================================

test_case "The plugins are installed"
if nvim_full_setup; then
  pass
else
  run_tests
  exit
fi

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
git() {
  command git -C "$NVIM_FULL_FILES" -c user.name=test -c user.email=test@example.com "$@"
}
mkdir "$NVIM_FULL_FILES/sub"
# Vim script: aerial.nvim knows its functions, and no language server is configured for it.
print -l 'function! One()' '  return 1 " TODO: more' 'endfunction' >"$NVIM_FULL_FILES/sub/a.vim"
git init --quiet --initial-branch=main
touch "$NVIM_FULL_FILES"/{b,c,d,e}.txt
git add .
git commit --quiet --message "add files"
git remote add origin git@github.com:owner/repo.git
print -l 'echo One()' 'echo One()' >>"$NVIM_FULL_FILES/sub/a.vim"

# In place of programs that take over the terminal. They note the directory and wait.
export STARTED="$NVIM_FULL/started"
for name in lazygit python3 node; do
  cat >"$NVIM_FULL/bin/$name" <<'SH'
#!/bin/sh
if [ "$1" = -cd ]; then # snacks.nvim asks where the configuration of lazygit is
  echo "$HOME"
  exit
fi
echo "${0##*/} ${PWD##*/}" >>"$STARTED"
exec cat
SH
  chmod +x "$NVIM_FULL/bin/$name"
done

# Type each key and wait for the window that it opens. The name of a window is its file type, or
# the title of the picker, or what the function `shown` below says.
nvim_full_run sub/a.vim <<'LUA'
child.lua([[
  vim.o.clipboard = "" -- not the clipboard of the machine that runs the test
  local file, editor = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  vim.ui.open = function(url)
    _G.opened = url
  end

  -- What the lists have to show
  local items = { { bufnr = file, lnum = 1, text = "entry" } }
  vim.fn.setqflist(items)
  vim.fn.setloclist(0, items)
  vim.diagnostic.set(vim.api.nvim_create_namespace("test"), file, {
    { lnum = 0, col = 0, message = "wrong", severity = vim.diagnostic.severity.ERROR },
  })
  local function lines(first, last)
    return { start = { line = first, character = 0 }, ["end"] = { line = last, character = 0 } }
  end
  local function location(first, last)
    return { uri = vim.uri_from_bufnr(file), range = lines(first, last) }
  end
  local symbol = { name = "One", kind = 12, range = lines(0, 2), selectionRange = lines(0, 1) }
  local answers = {
    initialize = {
      capabilities = {
        documentSymbolProvider = true,
        referencesProvider = true,
        workspaceSymbolProvider = true,
      },
    },
    ["textDocument/documentSymbol"] = { symbol },
    -- Two calls: with a single one trouble.nvim goes there and opens no list.
    ["textDocument/references"] = { location(3, 4), location(4, 5) },
    ["workspace/symbol"] = { { name = "One", kind = 12, location = location(0, 2) } },
  }
  -- A server that runs inside Neovim
  vim.lsp.start({
    name = "test",
    cmd = function()
      return {
        request = function(method, _, callback)
          vim.schedule(function()
            callback(nil, answers[method])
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

  local function name_of(win)
    local buf = vim.api.nvim_win_get_buf(win)
    local name, kind = vim.api.nvim_buf_get_name(buf), vim.bo[buf].filetype
    local title = vim.api.nvim_win_get_config(win).title or {}
    title = vim.trim(vim.iter(title):map(function(chunk)
      return chunk[1]
    end):join(""))
    if kind == "TelescopePrompt" then
      local picker = require("telescope.actions.state").get_current_picker(buf)
      if not picker or picker.prompt_title ~= "Find Files" then
        return picker and picker.prompt_title
      end
      return "Find Files in " .. vim.fs.basename(picker.cwd or vim.fn.getcwd())
    elseif kind == "snacks_picker_list" then
      local picker = Snacks.picker.get()[1]
      return picker and picker.opts.source .. " in " .. vim.fs.basename(picker:cwd())
    elseif kind == "snacks_terminal" then
      return title ~= "" and title or "terminal " .. (name:match("%w+$") or "")
    elseif kind == "trouble" then
      return "trouble " .. tostring((vim.w[win].trouble or {}).mode)
    elseif buf == file and Snacks.zen.win and Snacks.zen.win.win == win then
      return vim.api.nvim_win_get_width(win) == vim.o.columns and "zoom" or "zen"
    elseif vim.endswith(title, "Scratch") then
      return "scratch " .. kind
    elseif vim.wo[win].diff then
      return "diff with " .. (name:match("^%w+") or "")
    end
    return kind
  end

  function _G.shown()
    local names = { opened }
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if win ~= editor then
        table.insert(names, name_of(win))
      end
    end
    return names
  end

  function _G.close_all()
    opened = nil
    vim.cmd.stopinsert()
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if win ~= editor then
        pcall(vim.api.nvim_win_close, win, true)
      end
    end
    vim.cmd.diffoff({ bang = true })
    return #vim.api.nvim_list_wins() == 1 and vim.api.nvim_get_current_buf() == file
  end
]])
child.wait_for([[package.loaded["which-key"] ~= nil and vim.b.gitsigns_head ~= nil]])
child.wait_for("(vim.lsp.get_clients({ bufnr = 0 })[1] or {}).initialized")

-- Generous for a busy machine, until the first key fails.
local limit = 8000
local function report_windows(group, keys)
  local wrong = {}
  for _, case in ipairs(keys) do
    local key, expected = unpack(case)
    child.keys(key)
    local open = child.wait_for(("vim.tbl_contains(shown(), %q)"):format(expected), limit)
    if open ~= true then
      limit = 500
      local message = "%s should open %s, but there is: %s"
      local names = child.lua("return table.concat(shown(), ', ')")
      table.insert(wrong, message:format(key, expected, names))
    end
    child.keys("<Esc>")
    child.wait_for("close_all()", limit)
  end
  child.report(group, table.concat(wrong, "\n"))
end

report_windows("telescope", {
  { "<C-p>", "Find Files in files" },
  { "<Space>ff", "Find Files in files" },
  { "<Space>fF", "Find Files in files" },
  { "<Space>fd", "Find Files in nvim" },
  { "<Space>fp", "Find Files in lazy" },
  { "<Space>fr", "Oldfiles" },
  { "<Space>fg", "Live Grep" },
  { "<Space>fG", "Live Grep" },
  { "<Space>f/", "Find Word (function)" },
  { "<Space>fb", "Buffers" },
  { "<Space>bb", "Buffers" },
  { "<Space>fh", "Help" },
  { "<Space>fc", "Commands" },
  { "<Space>f:", "Command History" },
  { "<Space>fk", "Key Maps" },
  { "<Space>fm", "Marks" },
  { "<Space>fj", "Jumplist" },
  { "<Space>qf", "Quickfix" },
  { "<Space>fs", "LSP Document Symbols" },
  { "<Space>fS", "LSP Workspace Symbols" },
  { "<Space>cF", "Document Symbols" },
  { "<Space>fie", "Symbols" },
  { "<Space>fim", "Symbols" },
  { "<Space>fig", "Symbols" },
  { "<Space>st", "Find Todo" },
  { "<Space>gf", "Git Files" },
  { "<Space>gS", "Git Status" },
  { "<Space>gc", "Git Commits" },
  { "<Space>gC", "Git BCommits" },
  { "<Space>f;", "Git BCommits" }, -- the last one again
})
report_windows("git", {
  { "<Space>gg", "terminal lazygit" },
  { "<Space>gG", "terminal lazygit" },
  { "<Space>gl", "Git Blame" },
  { "<Space>gB", "https://github.com/owner/repo/blob/main/sub/a.vim#L1-L1" },
  { "<Space>gs", "fugitive" },
  { "<Space>gb", "fugitiveblame" },
  { "<Space>gd", "diff with fugitive" },
  { "<Space>gD", "diff with gitsigns" },
})
report_windows("lists", {
  { "<Space>tt", "trouble diagnostics" },
  { "<Space>tb", "trouble diagnostics" },
  { "<Space>tq", "trouble qflist" },
  { "<Space>tl", "trouble loclist" },
  { "<Space>tr", "trouble lsp_references" },
  { "gR", "trouble lsp_references" },
  { "<Space>ts", "trouble symbols" },
  { "<Space>tT", "trouble todo" },
  { "<Space>oa", "aerial" },
  { "<Space>oA", "aerial-nav" },
  { "<Space>u", "undotree" },
})
report_windows("others", {
  { "-", "explorer in files" },
  { "<Space>oE", "explorer in sub" },
  { "<Space>otp", "terminal python3" },
  { "<Space>otn", "terminal node" },
  { "<Space>ez", "zen" },
  { "<Space>eZ", "zoom" },
  { "<Space>nh", "snacks_notif_history" },
  { "<Space>nD", "snacks_dashboard" },
  { "<Space>xS", "scratch vim" },
  { "<Space>xs", "scratch in files" },
  { "<Space>xL", "scratch in files" },
  { "<C-t>", "NvMenu" },
})

child.lua("vim.notify('a note')")
child.wait_for("vim.tbl_contains(shown(), 'snacks_notif')", limit)
child.keys("<Space>nd")
child.report("notes_gone", child.wait_for("not vim.tbl_contains(shown(), 'snacks_notif')", limit))

-- Each key starts with the same five buffers and two windows on the third one.
child.lua([[
  function _G.open_all()
    vim.cmd("silent! only")
    for _, name in ipairs({ "sub/a.vim", "b.txt", "c.txt", "d.txt", "e.txt", "c.txt" }) do
      vim.cmd.edit(name)
    end
    vim.cmd.split()
  end

  -- "<open files> in <number of windows>"
  function _G.buffers()
    local names = vim.tbl_map(function(buffer)
      return vim.fs.basename(buffer.name)
    end, vim.fn.getbufinfo({ buflisted = 1 }))
    table.sort(names)
    return vim.trim(table.concat(names, " ") .. " in " .. vim.fn.winnr("$"))
  end
]])
local wrong_buffers = {}
for _, case in ipairs({
  { "<Space>bd", "a.vim b.txt d.txt e.txt in 2" },
  { "<Space>bl", "c.txt d.txt e.txt in 2" },
  { "<Space>br", "a.vim b.txt c.txt in 2" },
  { "<Space>bo", "c.txt in 2" },
  { "<Space>bO", "c.txt in 2" },
  { "<Space>bP", "c.txt in 2" }, -- all but the pinned one
  { "<Space>bD", "in 2" },
}) do
  local key, expected = unpack(case)
  child.lua("open_all()")
  if key == "<Space>bP" then
    child.keys("<Space>bp")
    child.wait_for("vim.g.BufferlinePinnedBuffers", limit)
    child.lua("vim.cmd.redrawtabline()") -- bufferline.nvim sorts the buffers when it draws them
  end
  child.keys(key)
  if child.wait_for(("buffers() == %q"):format(expected), limit) ~= true then
    limit = 500
    local message = "%s should leave %s, but there is: %s"
    table.insert(wrong_buffers, message:format(key, expected, child.lua("return buffers()")))
  end
end
child.report("buffers", table.concat(wrong_buffers, "\n"))
child.report("messages", child.lua("return vim.fn.execute('messages')"))
LUA

expect_fact "Every picker key opens its picker" telescope ""
expect_fact "Every git key opens its window" git ""
expect_fact "The keys for lists and outlines open them" lists ""
expect_fact "The keys for the explorer, terminals and notes open them" others ""
expect_fact "<leader>nd takes the notifications off the screen" notes_gone true
expect_fact "The keys that close buffers keep the others, and the windows" buffers ""
expect_fact "None of the keys leaves an error message" messages ""

test_case "lazygit starts in the working directory, or in that of the file"
assert_equals "$(grep lazygit "$STARTED")" $'lazygit files\nlazygit sub' && pass

run_tests
