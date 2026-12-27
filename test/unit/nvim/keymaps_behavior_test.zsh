#!/usr/bin/env zsh
# Test: what the mappings in src/neovim/keymaps/ do when their keys are typed
#
# Each case starts `nvim --clean` in a private home, loads the keymap modules from this checkout
# and feeds real keys. Cases that need a plugin add only that plugin to the runtime path, from
# the installed plugin directory; see need_plugins. Nothing uses the network.

source "${0:A:h:h:h}/lib/test_helpers.zsh"

if ! command -v nvim >/dev/null 2>&1; then
  echo "[SKIP] nvim is not installed"
  exit 77
fi

setup_test

# Where the plugins are, read before HOME moves.
export KEYMAP_TEST_PLUGINS="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/lazy"
export HOME="$TEST_TMP_DIR/home"
export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
unset NVIM NVIM_APPNAME VIMRUNTIME MACHINE_TYPE HOSTNAME
mkdir -p "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME"

cat >"$TEST_TMP_DIR/prelude.lua" <<'LUA'
local src = vim.env.DOTFILES_DIR .. "/src/neovim"
package.path = src .. "/?.lua;" .. src .. "/?/init.lua;" .. package.path

local failures = 0

function check(what, got, want)
  if not vim.deep_equal(got, want) then
    failures = failures + 1
    print(("%s\n  expected: %s\n  actual:   %s"):format(what, vim.inspect(want), vim.inspect(got)))
  end
end

function finish()
  vim.cmd(failures == 0 and "qa!" or "cquit 1")
end

function use(...)
  for _, name in ipairs({ ... }) do
    vim.opt.runtimepath:append(vim.env.KEYMAP_TEST_PLUGINS .. "/" .. name)
  end
end

-- Type keys as a user would, mappings included, and wait until they are used up.
function feed(keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, true, true), "mtx", false)
end

function buffer(lines, filetype)
  vim.cmd("enew!")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  vim.bo.filetype = filetype or ""
end

function lines()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

-- Record notifications in place of showing them.
notes = {}
vim.notify = function(message)
  table.insert(notes, message)
end
LUA

# Run Lua from stdin after the prelude. Fails with the output when a check failed, when the
# script raised an error, or when it never reached the end.
run_lua() {
  local script="$TEST_TMP_DIR/case.lua" output rc
  {
    print -r -- 'local ok, err = xpcall(function()'
    cat
    print -r -- 'end, debug.traceback)'
    print -r -- 'if not ok then print(err) vim.cmd("cquit 1") end'
    print -r -- 'finish()'
  } >"$script"
  output=$(cd "$HOME" && timeout 20 nvim --clean --headless -i NONE -n \
    -c "luafile $TEST_TMP_DIR/prelude.lua" -c "luafile $script" -c "cquit 3" 2>&1 </dev/null)
  rc=$?
  (( rc == 0 )) || fail "nvim exited with $rc: $output"
}

# Returns 1 when a plugin is missing, after calling skip. In a CI job that installs the plugins,
# which sets REQUIRE_NVIM_PLUGINS=1, it calls fail: a skip would hide that one has a new name.
need_plugins() {
  local name
  for name in "$@"; do
    [[ -d "$KEYMAP_TEST_PLUGINS/$name" ]] && continue
    if [[ "${REQUIRE_NVIM_PLUGINS:-0}" == 1 ]]; then
      fail "plugin $name is not installed, but REQUIRE_NVIM_PLUGINS is set"
    else
      skip "plugin $name is not installed"
    fi
    return 1
  done
}

describe "Keymap behavior"

# Print what need_plugins says, then how it counts and its status.
# Usage: verdict <value of REQUIRE_NVIM_PLUGINS> <plugin>...
verdict() (
  local rc=0
  FAILED=0 SKIPPED=0 REQUIRE_NVIM_PLUGINS="$1"
  need_plugins "${@:2}" || rc=$?
  print "$FAILED failed, $SKIPPED skipped, status $rc"
)

test_a_missing_plugin_skips_or_fails() {
  local KEYMAP_TEST_PLUGINS="$TEST_TMP_DIR/plugins" output
  mkdir -p "$KEYMAP_TEST_PLUGINS/here.nvim"
  assert_equals "$(verdict 1 here.nvim)" "0 failed, 0 skipped, status 0" "nothing is missing"
  output="$(verdict 0 here.nvim gone.nvim)"
  assert_equals "${output##*$'\n'}" "0 failed, 1 skipped, status 1" "a plugin is missing"
  output="$(verdict 1 here.nvim gone.nvim)"
  assert_equals "${output##*$'\n'}" "1 failed, 0 skipped, status 1" "a required plugin is missing"
  assert_contains "$output" "gone.nvim is not installed, but REQUIRE_NVIM_PLUGINS is set"
}

test_select_mode_types_over_the_selection() {
  run_lua <<'LUA'
    require("keymaps")
    -- 'gh' style selection, as a snippet placeholder leaves it
    local typing = { "print", "Jrint", "Krint", "Qrint", "<lt>rint", ">rint", "yrint", " drint" }
    for _, text in ipairs(typing) do
      buffer({ "first", "foo PLACE bar", "last" })
      vim.fn.setreg('"', "REGISTER")
      vim.api.nvim_win_set_cursor(0, { 2, 4 })
      feed("viw<C-g>" .. text .. "<Esc>")
      local typed = text:gsub("<lt>", "<")
      check("typing " .. typed, lines(), { "first", "foo " .. typed .. " bar", "last" })
    end
LUA
}

test_no_select_mode_mapping_starts_with_a_printable_key() {
  run_lua <<'LUA'
    require("keymaps")
    buffer({ "" }, "tex")
    vim.api.nvim_exec_autocmds("VimEnter", {})
    vim.wait(200, function() return false end)
    local found = {}
    for _, maps in ipairs({ vim.api.nvim_get_keymap("s"), vim.api.nvim_buf_get_keymap(0, "s") }) do
      for _, map in ipairs(maps) do
        local lhs = map.lhs:gsub("^<lt>", "<")
        if lhs == "<" or not vim.startswith(lhs, "<") then
          table.insert(found, map.lhs)
        end
      end
    end
    check("printable Select-mode mappings", found, {})
LUA
}

test_every_mapping_has_a_description() {
  run_lua <<'LUA'
    -- "mode key" of each mapping -> whether it has a description
    local function described()
      local found = {}
      for _, mode in ipairs({ "n", "x", "s", "o", "i", "c", "t" }) do
        local maps = vim.api.nvim_get_keymap(mode)
        for _, map in ipairs(vim.list_extend(maps, vim.api.nvim_buf_get_keymap(0, mode))) do
          found[mode .. " " .. map.lhs] = (map.desc or "") ~= ""
        end
      end
      return found
    end
    local before = described()
    require("keymaps")
    buffer({ "" }, "tex")
    local nameless, added = {}, 0
    for key, has_description in vim.spairs(described()) do
      if before[key] == nil then
        added = added + 1
      end
      -- Neovim's own mappings without one stay as they are.
      if not has_description and before[key] ~= false then
        table.insert(nameless, key)
      end
    end
    check("the mappings were added", added > 100, true)
    check("mappings without a description", nameless, {})
LUA
}

test_visual_paste_replaces_the_selection_in_place() {
  run_lua <<'LUA'
    require("keymaps")
    for _, key in ipairs({ "p", "<Space>p" }) do
      buffer({ "foo bar" })
      vim.fn.setreg('"', "NEW", "v")
      feed("wviw" .. key)
      check(key .. " at the end of a line", lines(), { "foo NEW" })
      check(key .. " keeps the register", vim.fn.getreg('"'), "NEW")

      buffer({ "a", "b", "c" })
      vim.fn.setreg('"', "NEW\n", "V")
      feed("GV" .. key)
      check(key .. " on the last line", lines(), { "a", "b", "NEW" })
      check(key .. " keeps the line register", vim.fn.getreg('"'), "NEW\n")
    end
LUA
}

test_ctrl_bracket_follows_a_help_link() {
  run_lua <<'LUA'
    require("keymaps")
    vim.cmd("help windows.txt")
    vim.fn.cursor(1, 1)
    assert(vim.fn.search([[|:split|]]) > 0, "no |:split| link in windows.txt")
    vim.cmd("normal! l")
    feed("<C-]>")
    check("help tag under the cursor", vim.api.nvim_get_current_line():match("%*:sp%*") , "*:sp*")
    check("notifications", notes, {})
LUA
}

test_visual_grep_searches_the_current_selection() {
  run_lua <<'LUA'
    local searched = {}
    package.loaded["telescope.builtin"] = {
      grep_string = function(opts) table.insert(searched, opts.search) end,
    }
    require("commands") -- has the search that the key runs
    require("keymaps")
    buffer({ "alpha beta gamma", "delta" })
    feed("viw<Space>fg<Esc>")
    feed("wwviw<Space>fg<Esc>")
    feed("ggV<Space>fg<Esc>")
    check("search strings", searched, { "alpha", "gamma", "alpha beta gamma" })
    check("notifications", notes, {})

    -- ripgrep searches line by line, so text from two lines would never be found.
    feed("ggVj<Space>fg")
    check("a search for two lines", #searched, 3)
    check("two lines say why", notes, { "Select text within one line to search for it" })
    check("the selection stays", vim.fn.mode(), "V")
LUA
}

test_every_hidden_grep_runs_the_same_search() {
  need_plugins telescope.nvim plenary.nvim || return 0
  if ! command -v rg >/dev/null 2>&1; then
    skip "ripgrep is not installed"
    return 0
  fi
  run_lua <<'LUA'
    vim.g.dotfiles = vim.env.DOTFILES_DIR
    use("telescope.nvim", "plenary.nvim")
    require("telescope") -- telescope.lua in src/neovim has the same name
    dofile(vim.g.dotfiles .. "/src/neovim/telescope.lua").setup()
    require("keymaps")

    -- Telescope gives this function another one that makes the command from the typed text.
    local finders, command_for = require("telescope.finders"), nil
    local new_job = finders.new_job
    finders.new_job = function(make_command, ...)
      command_for = make_command
      return new_job(make_command, ...)
    end
    local function search(text)
      command_for = nil
      feed("<Space>fG")
      assert(command_for, "no search started")
      require("telescope.actions").close(vim.api.nvim_get_current_buf())
      return command_for(text)
    end
    local first = search("needle")
    check("the text is searched for", first[#first], "needle")
    check("hidden files are searched", vim.tbl_contains(first, "--hidden"), true)
    for _ = 1, 2 do
      check("a later search", search("needle"), first)
    end
LUA
}

test_f5_runs_python_unless_a_session_is_active() {
  run_lua <<'LUA'
    local ran, continued = {}, 0
    package.loaded.snacks = {
      terminal = function(cmd, opts) table.insert(ran, { cmd, opts.cwd }) end,
    }
    package.preload.dap = function()
      return {
        session = function() return active end,
        continue = function() continued = continued + 1 end,
      }
    end
    require("keymaps")

    local dir = vim.uv.fs_realpath(vim.env.HOME) .. "/sub"
    vim.fn.mkdir(dir, "p")
    vim.cmd("edit sub/f.py")
    vim.bo.filetype = "python"
    feed("<F5>")
    check("command", ran, { { "python3 '" .. dir .. "/f.py'", dir } })
    check("F5 loads nvim-dap", package.loaded.dap ~= nil, false)

    buffer({ "" }, "swift")
    feed("<F5>")
    check("continue outside Python", continued, 1)

    active = {}
    vim.cmd("edit! sub/f.py")
    vim.bo.filetype = "python"
    feed("<F5>")
    check("continue in a session", continued, 2)
    check("no second run", #ran, 1)
LUA
}

test_editor_toggles_change_their_state() {
  need_plugins snacks.nvim || return 0
  run_lua <<'LUA'
    use("snacks.nvim")
    require("snacks").setup({})
    require("keymaps")
    buffer({ "text" })
    local states = {
      ew = function() return vim.wo.wrap end,
      es = function() return vim.wo.spell end,
      en = function() return vim.wo.number end,
      er = function() return vim.wo.relativenumber end,
      eh = function() return vim.o.hlsearch end,
      ec = function() return vim.wo.conceallevel > 0 end,
      ed = function() return vim.diagnostic.is_enabled() end,
    }
    for key, state in vim.spairs(states) do
      local before = state()
      feed("<Space>" .. key)
      check(key .. " first press", state(), not before)
      feed("<Space>" .. key)
      check(key .. " second press", state(), before)
    end
LUA
}

test_terminal_layouts_open_side_by_side() {
  need_plugins snacks.nvim || return 0
  run_lua <<'LUA'
    vim.o.columns, vim.o.lines = 160, 50
    vim.o.shell = "/bin/sh"
    use("snacks.nvim")
    require("snacks").setup({})
    require("keymaps")
    local editor = vim.api.nvim_get_current_win()
    local function shown()
      local found = {}
      for _, win in ipairs(vim.api.nvim_list_wins()) do
        if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "snacks_terminal" then
          local config = vim.api.nvim_win_get_config(win)
          local where = config.relative ~= "" and config.relative or config.split
          table.insert(found, where)
        end
      end
      table.sort(found)
      return found
    end
    local function press(key)
      vim.cmd("stopinsert")
      vim.api.nvim_set_current_win(editor)
      feed("<Space>" .. key)
    end
    press("ot")
    press("oT")
    check("ot then oT", shown(), { "below", "editor" })
    press("os")
    press("ov")
    -- the two bottom terminals share a row, so the second one is a split inside it
    local after = shown()
    check("terminal windows", #after, 4)
    local floats = vim.tbl_filter(function(where) return where == "editor" end, after)
    check("floating terminals", #floats, 1)
    check("a split on the right", vim.tbl_contains(after, "right"), true)
    press("oT")
    check("oT again hides only the float", #shown(), 3)
LUA
}

test_ai_keys_call_what_the_plugin_provides() {
  need_plugins codecompanion.nvim plenary.nvim || return 0
  # CodeCompanion reads its bundled prompts with the yaml parser.
  if [[ ! -e "$KEYMAP_TEST_PLUGINS/../site/parser/yaml.so" ]]; then
    skip "the yaml treesitter parser is not installed"
    return 0
  fi
  run_lua <<'LUA'
    use("codecompanion.nvim", "plenary.nvim", "../site")
    local cc = require("codecompanion")
    cc.setup({ opts = { log_level = "ERROR" } })
    vim.cmd("runtime plugin/codecompanion.lua")
    require("keymaps")

    local call
    local function record(name)
      return function(args)
        call = { name, prompt = args.user_prompt, range = args.range, sub = args.subcommand }
      end
    end
    cc.chat, cc.inline = record("chat"), record("inline")
    cc.prompt = function(alias, args)
      local known = require("codecompanion.helpers").get_prompt_aliases()
      call = { "prompt", alias = alias, known = vim.tbl_contains(known, alias), range = args.range }
    end
    local function press(keys)
      call = nil
      buffer({ "local x = 1" }, "lua")
      feed(keys)
      return call or {}
    end

    check("an", press("<Space>an"), { "chat", range = 0 })
    check("ai", press("<Space>ai"), { "inline", range = 0 })
    check("visual ai", press("viw<Space>ai"), { "inline", range = 2 })
    check("ae", press("viw<Space>ae"), { "prompt", alias = "explain", known = true, range = 2 })
    check("af", press("viw<Space>af"), { "prompt", alias = "fix", known = true, range = 2 })
    for key, word in pairs({ ar = "[Rr]eview", ao = "[Oo]ptimi", at = "tests", am = "comments" }) do
      local got = press("viw<Space>" .. key)
      check(key .. " opens a chat on the selection", { got[1], got.range, got.sub }, { "chat", 2 })
      check(key .. " asks for " .. word, (got.prompt or ""):match(word) ~= nil, true)
    end

    local stopped = 0
    cc.last_chat = function() return nil end
    check("as without a chat", press("<Space>as"), {})
    cc.last_chat = function() return { stop = function() stopped = stopped + 1 end } end
    check("as sends nothing", press("<Space>as"), {})
    check("as stops the chat", stopped, 1)
LUA
}

test_tex_buffers_keep_the_section_motions_of_vimtex() {
  need_plugins vimtex || return 0
  run_lua <<'LUA'
    -- In front, as lazy.nvim puts it: the ftplugin that comes first wins.
    vim.opt.runtimepath:prepend(vim.env.KEYMAP_TEST_PLUGINS .. "/vimtex")
    require("keymaps")
    vim.cmd("filetype plugin on")
    vim.cmd("runtime plugin/vimtex.vim")
    vim.fn.writefile({
      [[\documentclass{article}]], [[\begin{document}]],
      [[\section{One}]], "text", [[\section{Two}]], "text", [[\end{document}]],
    }, "paper.tex")
    vim.cmd("edit paper.tex")
    check("filetype", vim.bo.filetype, "tex")

    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    feed("]]")
    check("]] goes to the next section", vim.fn.line("."), 5)
    feed("[[")
    check("[[ goes back", vim.fn.line("."), 3)

    local missing, commands = {}, 0
    for _, mode in ipairs({ "n", "x" }) do
      for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, mode)) do
        local command = (map.rhs or ""):match("^<[Cc]md>(%u%w*)")
        if command then
          commands = commands + 1
          if vim.fn.exists(":" .. command) ~= 2 then
            table.insert(missing, map.lhs .. " " .. command)
          end
        end
      end
    end
    check("mappings that run a command were found", commands > 0, true)
    check("mappings to commands that do not exist", missing, {})
LUA
}

test_explorer_float_opens_a_floating_window() {
  need_plugins snacks.nvim || return 0
  run_lua <<'LUA'
    vim.o.columns, vim.o.lines = 160, 50
    use("snacks.nvim")
    require("snacks").setup({ explorer = {}, picker = {} })
    require("keymaps")
    -- The layout is a box of windows. Its root is a split for a sidebar.
    local function layout_of(key)
      feed("<Space>" .. key)
      local picker
      vim.wait(5000, function()
        picker = Snacks.picker.get({ source = "explorer" })[1]
        return picker ~= nil and picker.layout:valid()
      end, 10)
      assert(picker, key .. " opened no explorer")
      local relative = vim.api.nvim_win_get_config(picker.layout.root.win).relative
      picker:close()
      vim.wait(5000, function()
        return #Snacks.picker.get({ source = "explorer" }) == 0
      end, 10)
      return relative
    end
    check("oe is a sidebar", layout_of("oe"), "")
    check("of floats", layout_of("of"), "editor")
LUA
}

test_capitalized_file_commands_work_like_the_builtin_ones() {
  run_lua <<'LUA'
    require("keymaps")
    local function read(name)
      return vim.fn.filereadable(name) == 1 and vim.fn.readfile(name) or nil
    end
    local function run(command)
      local ok, err = pcall(vim.cmd, command)
      check(":" .. command, ok or err, true)
    end

    buffer({ "one" })
    run("W typo.txt")
    check(":W with a name", read("typo.txt"), { "one" })
    buffer({ "two" })
    vim.fn.writefile({ "old" }, "taken.txt")
    run("W! taken.txt")
    check(":W! overwrites", read("taken.txt"), { "two" })
    run([[W with\ space.txt | let g:after = 1]])
    check(":W with a space in the name", read("with space.txt"), { "two" })
    check("a command after |", vim.g.after, 1)

    vim.cmd("split")
    vim.cmd("enew")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "scrap" })
    vim.bo.bufhidden = "wipe"
    check(":Q refuses to drop changes", (pcall(vim.cmd, "Q")), false)
    run("Q!")
    check(":Q! closes the window", #vim.api.nvim_list_wins(), 1)

    vim.cmd("split wq.txt")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "wq" })
    run("Wq")
    check(":Wq writes", read("wq.txt"), { "wq" })
    check(":Wq closes the window", #vim.api.nvim_list_wins(), 1)

    vim.cmd("silent! %bwipeout!")
    for _, name in ipairs({ "a.txt", "b.txt" }) do
      vim.cmd("edit " .. name)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { name })
    end
    run("Wa")
    check(":Wa writes every buffer", { read("a.txt"), read("b.txt") }, { { "a.txt" }, { "b.txt" } })

    -- These two end the process, so another Neovim runs them.
    local function exits(command, code)
      local done = vim.system({
        vim.v.progpath, "--clean", "--headless", "-i", "NONE", "-n",
        "--cmd", "lua package.path = " .. vim.inspect(package.path),
        "-c", "lua require('keymaps.core')",
        "-c", "edit quit.txt", "-c", "call setline(1, 'changed')",
        "-c", command, "-c", "cquit 9",
      }, { timeout = 10000 }):wait()
      check(":" .. command .. " exit status", done.code, code)
    end
    exits("Qa", 9)
    exits("Qa!", 0)
    check(":Qa! writes nothing", read("quit.txt"), nil)
    exits("Wqa", 0)
    check(":Wqa writes", read("quit.txt"), { "changed" })
LUA
}

test_ctrl_s_saves_and_keeps_the_place() {
  run_lua <<'LUA'
    require("keymaps")
    vim.cmd("edit save.txt")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "hello" })

    feed("i<C-s>X<Esc>")
    check("typing goes on at column 0", lines(), { "Xhello" })
    check("the text at the time was saved", vim.fn.readfile("save.txt"), { "hello" })
    feed("A<C-s>Y<Esc>")
    check("typing goes on at the end", lines(), { "XhelloY" })

    feed("<C-s>")
    check("Normal mode saves", vim.fn.readfile("save.txt"), { "XhelloY" })
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "changed" })
    feed("viw<C-s>")
    check("Visual mode saves", vim.fn.readfile("save.txt"), { "changed" })
    check("Visual mode ends", vim.fn.mode(), "n")
LUA
}

test_join_takes_a_count_and_leaves_marks_alone() {
  run_lua <<'LUA'
    require("keymaps")
    buffer({ "a one", "b", "c", "d", "e", "f" })
    vim.api.nvim_buf_set_mark(0, "z", 6, 0, {})
    vim.api.nvim_win_set_cursor(0, { 1, 2 })
    feed("3J")
    check("3J joins three lines", lines(), { "a one b c", "d", "e", "f" })
    check("the cursor stays", vim.api.nvim_win_get_cursor(0), { 1, 2 })
    check("mark z follows its line", vim.api.nvim_buf_get_mark(0, "z"), { 4, 0 })
    feed("J")
    check("J joins two lines", lines(), { "a one b c d", "e", "f" })
    feed(".")
    check(". repeats it", lines(), { "a one b c d e", "f" })
    feed("u")
    check("u undoes one join", lines(), { "a one b c d", "e", "f" })

    vim.bo.modifiable = false
    vim.v.errmsg = ""
    local echo, highlight = vim.api.nvim_echo, nil
    vim.api.nvim_echo = function(chunks, history, opts)
      highlight = chunks[1][2] or opts.err and "ErrorMsg"
      return echo(chunks, history, opts)
    end
    feed("J")
    check("a buffer that cannot change", vim.v.errmsg:match("^E%d+"), "E21")
    check("the message looks like an error", highlight, "ErrorMsg")
LUA
}

test_line_end_keys_follow_the_wrap_option() {
  run_lua <<'LUA'
    require("keymaps")
    vim.o.columns = 80
    vim.wo.number, vim.wo.signcolumn = false, "no"
    buffer({ ("x"):rep(300), ("y"):rep(300) })
    local function column(keys)
      feed(keys)
      return vim.fn.col(".")
    end

    vim.wo.wrap = true
    check("wrap: $ ends the screen line", column("gg0$"), 80)
    check("wrap: 0 starts the screen line", column("gj0"), 81)
    check("wrap: 2$ goes to the end of the next line", column("gg2$"), 300)
    check("wrap: 2$ changes the line", vim.fn.line("."), 2)

    vim.wo.wrap = false
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    check("nowrap: $ ends the line", column("$"), 300)
    check("nowrap: 0 starts the line", column("0"), 1)
LUA
}

test_delete_without_yanking_does_not_clash_with_the_debug_keys() {
  run_lua <<'LUA'
    require("keymaps")
    -- As the nvim-dap spec does: longer keys below <leader>d.
    local debugged = 0
    for _, key in ipairs({ "di", "db", "dt" }) do
      vim.keymap.set("n", "<leader>" .. key, function() debugged = debugged + 1 end)
    end
    for keys, want in pairs({
      ["<Space>Diw"] = " bar(baz)",
      ["<Space>Dt("] = "(baz)",
      ["f(<Space>Di("] = "foo bar()",
      ["wviw<Space>D"] = "foo (baz)",
      ["<Space>Dd"] = "",
    }) do
      buffer({ "foo bar(baz)" })
      vim.fn.setreg('"', "KEPT")
      feed(keys)
      check(keys, table.concat(lines(), "|"), want)
      check(keys .. " keeps the register", vim.fn.getreg('"'), "KEPT")
    end
    check("debug keys pressed", debugged, 0)
LUA
}

test_file_keys_keep_the_column() {
  need_plugins vim-fetch || return 0
  run_lua <<'LUA'
    use("vim-fetch")
    vim.cmd("runtime plugin/fetch.vim")
    require("keymaps")
    vim.fn.writefile({ "one", "two two", "three", "four" }, "target.txt")

    -- What is on the screen after opening `text` with `key`: tabs, windows in this tab, place.
    local function press(key, text)
      vim.cmd("silent! %bwipeout!")
      buffer({ text })
      local origin = vim.api.nvim_get_current_win()
      vim.v.errmsg, notes = "", {}
      feed(key)
      return {
        file = vim.fs.basename(vim.api.nvim_buf_get_name(0)),
        cursor = vim.api.nvim_win_get_cursor(0),
        tabs = #vim.api.nvim_list_tabpages(),
        layout = vim.fn.winlayout()[1],
        moved = vim.api.nvim_get_current_win() ~= origin,
      }
    end
    for key, place in vim.spairs({
      gf = { tabs = 1, layout = "leaf", moved = false },
      gs = { tabs = 1, layout = "col", moved = true },
      gv = { tabs = 1, layout = "row", moved = true },
      gt = { tabs = 2, layout = "leaf", moved = true },
      gw = { tabs = 2, layout = "leaf", moved = true },
    }) do
      for text, cursor in vim.spairs({
        ["target.txt:2:4"] = { 2, 3 },
        ["target.txt:3"] = { 3, 0 },
        ["target.txt"] = { 1, 0 },
      }) do
        local want = vim.tbl_extend("error", { file = "target.txt", cursor = cursor }, place)
        check(key .. " on " .. text, press(key, text), want)
      end
      local stay = { file = "", cursor = { 1, 0 }, tabs = 1, layout = "leaf", moved = false }
      check(key .. " on a missing file", press(key, "missing.txt:2:4"), stay)
      local message = vim.v.errmsg .. table.concat(notes)
      check(key .. " says why", message:match("E447") ~= nil, true)
    end
LUA
}

test_diagnostic_keys_jump_and_show_the_message() {
  run_lua <<'LUA'
    local deprecated = {}
    vim.deprecate = function(name)
      table.insert(deprecated, name)
    end
    require("keymaps")
    buffer({ "zero", "one", "two", "three", "four" })
    local severity = vim.diagnostic.severity
    local function at(line, level)
      return { lnum = line, col = 0, message = "message " .. line, severity = level }
    end
    vim.diagnostic.set(vim.api.nvim_create_namespace("test"), 0, {
      at(0, severity.ERROR), at(1, severity.WARN), at(3, severity.WARN), at(4, severity.ERROR),
    })
    local editor = vim.api.nvim_get_current_win()
    for key, line in vim.spairs({
      ["]w"] = 4, ["[w"] = 2, ["2]w"] = 5, ["2[w"] = 1,
      -- One error is on each side, so the second one is found around the end of the buffer.
      ["]W"] = 5, ["[W"] = 1, ["2]W"] = 1, ["2[W"] = 5,
      -- Neovim's own keys
      ["]d"] = 4, ["[d"] = 2, ["2]d"] = 5, ["]D"] = 5, ["[D"] = 1,
    }) do
      vim.api.nvim_win_set_cursor(editor, { 3, 0 })
      feed(key)
      local float
      vim.wait(2000, function()
        for _, win in ipairs(vim.api.nvim_list_wins()) do
          if vim.api.nvim_win_get_config(win).relative ~= "" then
            float = win
          end
        end
        return float ~= nil
      end, 5)
      check(key .. " goes to line", vim.api.nvim_win_get_cursor(editor)[1], line)
      check(key .. " keeps the focus", vim.api.nvim_get_current_win(), editor)
      local float_buffer = float and vim.api.nvim_win_get_buf(float)
      local shown = float and vim.api.nvim_buf_get_lines(float_buffer, 0, -1, false) or {}
      local text = table.concat(shown, " ")
      check(key .. " shows the message", text:match("message %d"), "message " .. line - 1)
      if float then
        vim.api.nvim_win_close(float, true)
      end
    end
    check("deprecated options", vim.tbl_filter(function(name)
      return name:find("float") ~= nil
    end, deprecated), {})
LUA
}

test_scratch_picker_survives_a_damaged_usage_file() {
  run_lua <<'LUA'
    local opened = {}
    package.loaded.snacks = {
      scratch = function(opts) table.insert(opened, opts.ft) end,
    }
    local offered
    vim.ui.select = function(items, _, on_choice)
      offered = items
      for index, item in ipairs(items) do
        if item:match("^lua") then
          return on_choice(item, index)
        end
      end
    end
    require("keymaps")
    local usage = vim.fn.stdpath("data") .. "/scratch_usage.json"
    vim.fn.mkdir(vim.fs.dirname(usage), "p")
    for _, content in ipairs({ "{bad", '{"lua":3', "null", '"text"', "7", "" }) do
      vim.fn.writefile({ content }, usage)
      offered = nil
      feed("<Space>xn")
      check("types offered with " .. content, offered and #offered > 5, true)
      check("count started again after " .. content, vim.fn.readfile(usage), { '{"lua":1}' })
    end
    check("scratch buffers opened", opened, { "lua", "lua", "lua", "lua", "lua", "lua" })

    feed("<Space>xn")
    check("the most used type comes first", offered[1], "lua (1)")
LUA
}

run_test_functions
run_tests
rc=$?
cleanup_test
exit $rc
