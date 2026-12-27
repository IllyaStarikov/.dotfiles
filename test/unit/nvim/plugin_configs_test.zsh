#!/usr/bin/env zsh
# What the plugins do when their keys are typed into the complete config: pickers, lists,
# terminals, git windows, the keys that close buffers, and starting a program in the debugger.
# Also that Neovim can read every Lua file of the config, which needs no plugins.
#
# keymaps_lazy_plugins_test.zsh covers the keys of plugins that are not loaded yet, and the files
# in test/functional/ the settings of single plugins.

source "${0:A:h:h:h}/lib/test_helpers.zsh"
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

# bugreport and many tests start the config with CI set, and must not change the installed
# plugins. For its other matcher, blink.cmp downloads a library into the directory of the plugin.
test_case "blink.cmp matches in Lua when CI is set"
matcher() { # nvim_sandbox_exec removes CI
  env "$@" HOME="$NVIM_SANDBOX/home" timeout 60 nvim --clean --headless -i NONE \
    -c "lua io.stdout:write(dofile(vim.env.DOTFILES_DIR ..
      '/src/neovim/plugins/completion.lua').fuzzy.implementation)" -c 'qa!' 2>&1 </dev/null
}
assert_equals "$(matcher CI=true), $(matcher -u CI)" "lua, prefer_rust_with_warning" && pass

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
touch "$NVIM_FULL_FILES"/{b,c,d,e}.txt "$NVIM_FULL_FILES/.hidden"
git add .
git commit --quiet --message "add files"
git remote add origin git@github.com:owner/repo.git
print -l 'echo One()' 'echo One()' >>"$NVIM_FULL_FILES/sub/a.vim"

# In place of programs that take over the terminal: one program under three names, which shows its
# name and directory, and waits.
cat >"$NVIM_FULL/bin/lazygit" <<'SH'
#!/bin/sh
if [ "$1" = -cd ]; then # snacks.nvim asks where the configuration of lazygit is
  echo "$HOME"
  exit
fi
echo "${0##*/} in ${PWD##*/}"
exec cat
SH
chmod +x "$NVIM_FULL/bin/lazygit"
ln -s lazygit "$NVIM_FULL/bin/python3"
ln -s lazygit "$NVIM_FULL/bin/node"
# macOS checks a program when it runs for the first time. On a busy machine that takes seconds.
"$NVIM_FULL/bin/lazygit" -cd >/dev/null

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
  for _, buf in ipairs({ file, vim.fn.bufadd("b.txt") }) do
    vim.diagnostic.set(vim.api.nvim_create_namespace("test"), buf, {
      { lnum = 0, col = 0, message = "wrong", severity = vim.diagnostic.severity.ERROR },
    })
  end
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

  -- Whether a picker lists a file whose name starts with a dot
  local function lists_hidden(picker)
    if picker.manager then -- there is none before the search has started
      for entry in picker.manager:iter() do
        if vim.startswith(vim.fs.basename(entry[1]), ".") then
          return true
        end
      end
    end
    return false
  end

  -- The files that the entries of a symbol picker come from, each known by its first entry
  local function symbol_files(picker)
    local listed = {}
    for _, entry in ipairs(picker.finder.results) do
      listed[entry.ordinal] = true
    end
    local names = {}
    for _, path in ipairs(vim.api.nvim_get_runtime_file("data/telescope-sources/*.json", true)) do
      local first = vim.json.decode(vim.fn.readblob(path))[1]
      if listed[table.concat(first, " ")] then
        table.insert(names, vim.fn.fnamemodify(path, ":t:r"))
      end
    end
    return table.concat(names, " and ")
  end

  -- Says what sets a window apart from those of the other keys.
  local function name_of(win)
    local buf = vim.api.nvim_win_get_buf(win)
    local name, kind = vim.api.nvim_buf_get_name(buf), vim.bo[buf].filetype
    local title = vim.api.nvim_win_get_config(win).title or {}
    title = vim.trim(vim.iter(title):map(function(chunk)
      return chunk[1]
    end):join(""))
    if kind == "TelescopePrompt" then
      local picker = require("telescope.actions.state").get_current_picker(buf)
      local what = picker and picker.prompt_title
      if what == "Find Files" then
        local directory = vim.fs.basename(picker.cwd or vim.fn.getcwd())
        return "Find Files in " .. directory .. (lists_hidden(picker) and " with hidden ones" or "")
      elseif what == "Symbols" then
        return "Symbols of " .. symbol_files(picker)
      end
      return what
    elseif kind == "snacks_picker_list" then
      local picker = Snacks.picker.get()[1]
      return picker and picker.opts.source .. " in " .. vim.fs.basename(picker:cwd())
    elseif kind == "snacks_terminal" then
      return title ~= "" and title or vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
    elseif kind == "trouble" then
      local mode = tostring((vim.w[win].trouble or {}).mode)
      local count = mode == "diagnostics" and " " .. #require("trouble").get_items(mode) or ""
      return "trouble " .. mode .. count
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
  { "<Space>fF", "Find Files in files with hidden ones" },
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
  { "<Space>fie", "Symbols of emoji" },
  { "<Space>fim", "Symbols of latex and math" },
  { "<Space>fig", "Symbols of gitmoji" },
  { "<Space>st", "Find Todo" },
  { "<Space>gf", "Git Files" },
  { "<Space>gS", "Git Status" },
  { "<Space>gc", "Git Commits" },
  { "<Space>gC", "Git BCommits" },
  { "<Space>f;", "Git BCommits" }, -- the last one again
})
report_windows("git", {
  { "<Space>gg", "lazygit in files" },
  { "<Space>gG", "lazygit in sub" }, -- the directory of the file
  { "<Space>gl", "Git Blame" },
  { "<Space>gB", "https://github.com/owner/repo/blob/main/sub/a.vim#L1-L1" },
  { "<Space>gs", "fugitive" },
  { "<Space>gb", "fugitiveblame" },
  { "<Space>gd", "diff with fugitive" },
  { "<Space>gD", "diff with gitsigns" },
})
report_windows("lists", {
  { "<Space>tt", "trouble diagnostics 2" },
  { "<Space>tb", "trouble diagnostics 1" }, -- those of this buffer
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
  { "<Space>otp", "python3 in files" },
  { "<Space>otn", "node in files" },
  { "<Space>ez", "zen" },
  { "<Space>eZ", "zoom" },
  { "<Space>nh", "snacks_notif_history" },
  { "<Space>nD", "snacks_dashboard" },
  { "<Space>xS", "scratch vim" },
  { "<Space>xs", "scratch in files" },
  { "<Space>xL", "scratch in files" },
  { "<C-t>", "NvMenu" },
})

-- Without a timeout only the key can take the note away.
child.lua("vim.notify('a note', nil, { timeout = false })")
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

# =============================================================================
# DEBUGGING
# =============================================================================

# In place of the debug adapters: speaks their protocol, notes which program it has to start, and
# ends the session.
export LAUNCHED="$NVIM_FULL/launched"
touch "$LAUNCHED"
cat >"$NVIM_FULL/adapter.lua" <<'LUA'
local name, port = arg[1], tonumber(arg[#arg])
local received, closed = "", false
local input, output

local function read(_, data)
  received = received .. (data or "")
  closed = data == nil
end
if port then
  -- The addresses of the real programs
  local host = name == "codelldb" and "127.0.0.1" or "localhost"
  local server = assert(vim.uv.new_tcp())
  assert(server:bind(vim.uv.getaddrinfo(host, nil, { protocol = "tcp" })[1].addr, port))
  assert(server:listen(1, function()
    input = assert(vim.uv.new_tcp())
    server:accept(input)
    output = input
    input:read_start(read)
  end))
else
  input, output = assert(vim.uv.new_pipe()), assert(vim.uv.new_pipe())
  input:open(0)
  output:open(1)
  input:read_start(read)
end

-- The next request, or nil when Neovim has closed the connection
local function receive()
  local request
  vim.wait(30000, function()
    local length, rest = received:match("^Content%-Length: (%d+)\r\n\r\n(.*)$")
    length = tonumber(length)
    if length and #rest >= length then
      request, received = vim.json.decode(rest:sub(1, length)), rest:sub(length + 1)
    end
    return request ~= nil or closed
  end, 5)
  return request
end

local count = 0
local function send(message)
  count = count + 1
  message.seq = count
  local body = vim.json.encode(message)
  output:write(("Content-Length: %d\r\n\r\n%s"):format(#body, body))
end

for request in receive do
  if request.command == "launch" then
    local program = vim.fs.relpath(vim.env.NVIM_FULL_FILES, request.arguments.program)
    vim.fn.writefile({ name .. " " .. tostring(program) }, vim.env.LAUNCHED, "a")
  end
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
# One program under four names. As cargo, which the configuration asks for the name of a Rust
# program, it knows nothing. Neovim ends an adapter with a signal, and expects status 0.
# debugpy-adapter gets its requests on stdin. dash, the sh of Ubuntu, connects 0 to /dev/null in a
# background command, also for <&0, so they have to come through another descriptor.
cat >"$NVIM_FULL/bin/debugpy-adapter" <<'SH'
#!/bin/sh
[ "${0##*/}" = cargo ] && exit 1
trap 'exit 0' INT TERM
exec 3<&0
nvim -i NONE -n -u NONE -l "$NVIM_FULL/adapter.lua" "${0##*/}" "$@" <&3 &
wait
SH
chmod +x "$NVIM_FULL/bin/debugpy-adapter"
for name in codelldb js-debug-adapter cargo; do
  ln -s debugpy-adapter "$NVIM_FULL/bin/$name"
done
"$NVIM_FULL/bin/cargo" # the first run, as above
export NVIM_FULL
touch "$NVIM_FULL_FILES"/main.{c,cpp,js,py,rs,swift,ts,zig}

nvim_full_run <<'LUA'
child.lua([[
  vim.lsp.start = function() end -- no language servers
  require("mason-registry").get_installed_package_names = function()
    return { "codelldb", "debugpy", "js-debug-adapter" }
  end

  -- The entry of the open picker that <CR> takes
  function _G.selected()
    local picker = Snacks.picker.get()[1]
    local item = picker and picker:current()
    return item and item.text or ""
  end
]])

local limit = 8000 -- until the first program does not start
-- Answer a question of the debugger, unless it does not come.
local function answer(question, keys)
  local asked = child.wait_for(question, limit) ~= "(timed out)"
  if asked then
    child.keys(keys)
  end
  return asked
end
for _, case in ipairs({
  { "main.py", "<Space>dc" }, -- there, <F5> runs the program without the debugger
  { "main.js", "<F5>" },
  { "main.ts", "<F5>" },
  -- These have to be compiled first, so the debugger asks where the program is.
  { "main.c", "<F5>", "app" },
  { "main.cpp", "<F5>", "app" },
  { "main.rs", "<F5>", "app" },
  { "main.swift", "<F5>", "app" },
  { "main.zig", "<F5>", "app" },
}) do
  local file, key, program = unpack(case)
  child.lua("vim.fn.writefile({}, vim.env.LAUNCHED) vim.cmd.edit(...)", file)
  child.keys(key)
  local path = ("<C-u>%s/%s<CR>"):format(vim.env.NVIM_FULL_FILES, program)
  local answered = not program
    or answer("selected():find('LLDB: Launch', 1, true)", "<CR>")
      and answer("vim.fn.getcmdprompt() == 'Path to executable: '", path)
  local launched = answered and child.wait_for("vim.fn.readfile(vim.env.LAUNCHED)[1]", limit)
    or "(did not ask for the program)"
  child.report(file, launched)
  if vim.startswith(launched, "(") then
    limit = 1500
    child.keys("<Esc><Esc>")
  end
  child.wait_for("not require('dap').session()", 8000)
end
child.report("messages", child.lua([[
  return vim.iter(Snacks.notifier.get_history()):map(function(item)
    -- On a busy machine an adapter may need longer than nvim-dap expects.
    local slow = item.msg:find("Either the adapter is slow", 1, true)
    return item.title == "DAP" and not slow and item.msg or nil
  end):join("\n") .. vim.fn.execute("messages")
]]))
LUA

expect_fact "<leader>dc debugs a Python file" main.py "debugpy-adapter main.py"
expect_fact "<F5> debugs a JavaScript file" main.js "js-debug-adapter main.js"
expect_fact "<F5> debugs a TypeScript file" main.ts "js-debug-adapter main.ts"
expect_fact "<F5> debugs a C program" main.c "codelldb app"
expect_fact "<F5> debugs a C++ program" main.cpp "codelldb app"
expect_fact "<F5> debugs a Rust program" main.rs "codelldb app"
expect_fact "<F5> debugs a Swift program" main.swift "codelldb app"
expect_fact "<F5> debugs a Zig program" main.zig "codelldb app"
expect_fact "The debugger reports no problem" messages ""

run_tests
