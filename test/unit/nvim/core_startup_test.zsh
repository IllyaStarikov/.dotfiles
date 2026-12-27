#!/usr/bin/env zsh
# Test: what the Neovim config does while it starts, and how it follows theme changes.
# Runs init.lua in a sandbox (see test/lib/nvim_sandbox.zsh).

source "${0:A:h:h:h}/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_sandbox.zsh"

nvim_sandbox_init || exit $?
trap nvim_sandbox_cleanup EXIT

describe "Neovim startup"

test_modules_never_come_from_the_current_directory() {
  local module
  for module in ui lsp commands utils work work-init autocmds; do
    print 'vim.g.shadowed = 1' >"$NVIM_SANDBOX/work/$module.lua"
  done
  nvim_sandbox_config <<'LUA'
assert(vim.g.shadowed == nil, "a file in the current directory ran")
assert(vim.fn.exists(":Format") == 2, ":Format is missing")
for _, name in ipairs({ "path", "cpath" }) do
  for _, entry in ipairs(vim.split(package[name], ";", { plain = true })) do
    assert(vim.startswith(entry, "/"), "relative entry in package." .. name .. ": " .. entry)
  end
end
LUA
  local rc=$?
  rm -f "$NVIM_SANDBOX"/work/*.lua
  return $rc
}

test_every_module_loads_and_defines_its_commands() {
  nvim_sandbox_config <<'LUA'
local errors = vim.g.dotfiles_load_errors
assert(type(errors) == "table" and #errors == 0, "load errors: " .. vim.inspect(errors))
for _, name in ipairs({
  "BufOnly", "CopyPath", "DiffSaved", "ErrorLog", "Fixy", "FixyAuto", "FixyStatus", "Format",
  "FormatJSON", "ProjectRoot", "ReloadTheme", "SearchProject", "Theme", "WorkStatus",
}) do
  assert(vim.fn.exists(":" .. name) == 2, ":" .. name .. " is missing")
end
LUA
}

test_a_module_that_fails_to_load_is_reported() {
  nvim_sandbox_config --cmd 'lua package.preload.commands = function() error("no commands") end' \
    <<'LUA'
local errors = vim.g.dotfiles_load_errors
assert(#errors == 1, vim.inspect(errors))
assert(errors[1]:find("commands", 1, true) and errors[1]:find("no commands", 1, true), errors[1])
assert(vim.fn.exists(":Fixy") == 2, "the modules after the broken one did not load")
LUA
}

test_broken_work_detection_is_reported_and_the_rest_loads() {
  nvim_sandbox_config --cmd 'lua package.preload["work-init"] = function() error("no init") end' \
    <<'LUA'
local messages = vim.fn.execute("messages")
assert(messages:find("work%-init: [^\n]*no init"), "messages: " .. messages)
local errors = vim.g.dotfiles_load_errors
assert(#errors == 1 and errors[1]:find("work%-init: .*no init"), vim.inspect(errors))
assert(vim.fn.exists(":Fixy") == 2, "the config after work-init did not load")
LUA
}

test_a_core_module_that_fails_to_load_is_reported_with_the_reason() {
  nvim_sandbox_config --cmd 'lua package.preload["core.search"] = function() error("xyz") end' \
    <<'LUA'
local messages = vim.fn.execute("messages")
assert(messages:find("core.search: [^\n]*xyz"), "messages: " .. messages)
local errors = vim.g.dotfiles_load_errors
assert(#errors == 1 and errors[1]:find("core.search: .*xyz"), vim.inspect(errors))
assert(vim.o.foldlevelstart == 99, "the core modules after the broken one did not load")
LUA
}

test_an_old_neovim_gets_one_error_and_the_core_options() {
  nvim_sandbox_config --cmd 'lua local has = vim.fn.has; vim.fn.has = function(feature)
      return feature:find("^nvim%-0%.1[2-9]") and 0 or has(feature) end' <<'LUA'
local messages = vim.trim(vim.fn.execute("messages"))
assert(messages:find("needs Neovim 0.12", 1, true), "messages: " .. messages)
assert(not messages:find("\n"), "more than one message: " .. messages)
assert(vim.o.scrolloff == 8 and vim.o.undofile, "the core options are not set")
for _, module in ipairs({ "ui", "keymaps", "plugins", "work" }) do
  assert(package.loaded[module] == nil, module .. " was loaded")
end
LUA
}

test_writes_are_protected_by_a_backup() {
  nvim_sandbox_config <<'LUA'
assert(vim.o.writebackup, "'writebackup' is off")
LUA
}

test_startup_messages_stay_in_the_history() {
  nvim_sandbox_driver <<'LUA'
local driver = dofile(vim.env.NVIM_SANDBOX .. "/ui.lua")
local ui = driver.start({
  "--cmd",
  "autocmd UIEnter * lua vim.schedule(function()"
    .. " vim.api.nvim_echo({ { 'late startup error' } }, true, { err = true }) end)",
})
-- Longer than any deferred cleanup of the message history would take.
vim.wait(500)
local messages = ui.lua("return vim.fn.execute('messages')")
ui.stop()
assert(messages:find("late startup error", 1, true), "messages: " .. messages)
LUA
}

test_startup_errors_are_logged_only_with_a_ui() {
  local log="$NVIM_SANDBOX/home/.local/state/nvim/startup_errors.log"
  local message="echomsg 'E999: from the test'"
  rm -f "$log"

  # Quit from VimEnter, where the log is written; "-c qall" would leave before it.
  nvim_sandbox_exec --headless --cmd "$message" -c 'autocmd VimEnter * qall!' >/dev/null
  if [[ -e "$log" ]]; then
    fail "a headless run wrote $log"
    return 1
  fi

  NVIM_TEST_MESSAGE="$message" nvim_sandbox_driver <<'LUA' || return 1
local driver = dofile(vim.env.NVIM_SANDBOX .. "/ui.lua")
driver.start({ "--cmd", vim.env.NVIM_TEST_MESSAGE }).stop()
LUA
  assert_file_contains "$log" "E999: from the test"
}

# A theme file, generated colorschemes, and a count of ColorScheme events.
theme_dir="$NVIM_SANDBOX/home/.config/theme"
colors_dir="$NVIM_SANDBOX/home/.cache/nvim/colors"
mkdir -p "$theme_dir" "$colors_dir"
for theme in tokyonight_{day,moon,night,storm}; do
  print "vim.cmd('highlight clear'); vim.g.colors_name = '$theme'" >"$colors_dir/$theme.lua"
done
cat >"$NVIM_SANDBOX/theme.lua" <<'LUA'
local M = {}
function M.write(theme)
  local file = vim.env.HOME .. "/.config/theme/current-theme.sh"
  vim.fn.writefile({ 'export MACOS_THEME="' .. theme .. '"' }, file)
end
function M.start()
  M.write("tokyonight_moon")
  local ui = dofile(vim.env.NVIM_SANDBOX .. "/ui.lua").start({
    "--cmd",
    "let g:applied = 0 | autocmd ColorScheme * let g:applied += 1",
  })
  -- lazy.nvim sends this event once it has loaded the plugins.
  ui.lua("vim.api.nvim_exec_autocmds('User', { pattern = 'LazyVimStarted' })")
  -- Plugins define their highlights when ColorScheme fires; `highlight clear` drops them.
  ui.lua([[
    local function define() vim.api.nvim_set_hl(0, "FromAPlugin", { bg = "#123456" }) end
    vim.api.nvim_create_autocmd("ColorScheme", { callback = define })
    define()
    vim.g.applied = 0
  ]])
  return ui
end
function M.state(ui)
  return ui.lua([[return {
    theme = vim.g.colors_name,
    applied = vim.g.applied,
    plugin_bg = vim.api.nvim_get_hl(0, { name = "FromAPlugin" }).bg or "cleared",
  }]])
end
return M
LUA

test_focus_without_a_theme_change_leaves_highlights_alone() {
  nvim_sandbox_driver <<'LUA'
local theme = dofile(vim.env.NVIM_SANDBOX .. "/theme.lua")
local ui = theme.start()
ui.lua("vim.api.nvim_exec_autocmds('FocusGained', {})")
local state = theme.state(ui)
ui.stop()
assert(state.theme == "tokyonight_moon", vim.inspect(state))
assert(state.applied == 0 and state.plugin_bg == 0x123456, vim.inspect(state))
LUA
}

test_theme_command_survives_a_focus_change() {
  nvim_sandbox_driver <<'LUA'
local theme = dofile(vim.env.NVIM_SANDBOX .. "/theme.lua")
local ui = theme.start()
ui.lua("vim.cmd('Theme tokyonight_storm')")
ui.lua("vim.api.nvim_exec_autocmds('FocusGained', {})")
local chosen = theme.state(ui).theme
theme.write("tokyonight_night")
ui.lua("vim.api.nvim_exec_autocmds('FocusGained', {})")
local switched = theme.state(ui).theme
ui.stop()
assert(chosen == "tokyonight_storm", "after :Theme and a focus change: " .. chosen)
assert(switched == "tokyonight_night", "after a change of the theme file: " .. switched)
LUA
}

test_theme_change_seen_on_focus_reaches_plugins() {
  nvim_sandbox_driver <<'LUA'
local theme = dofile(vim.env.NVIM_SANDBOX .. "/theme.lua")
local ui = theme.start()
theme.write("tokyonight_storm")
ui.lua("vim.api.nvim_exec_autocmds('FocusGained', {})")
local state = theme.state(ui)
ui.stop()
assert(state.theme == "tokyonight_storm", vim.inspect(state))
assert(state.applied == 1 and state.plugin_bg == 0x123456, vim.inspect(state))
LUA
}

test_theme_change_saved_in_the_editor_reaches_plugins() {
  nvim_sandbox_driver <<'LUA'
local theme = dofile(vim.env.NVIM_SANDBOX .. "/theme.lua")
local ui = theme.start()
ui.lua([[
  vim.cmd.edit(vim.env.HOME .. "/.config/theme/current-theme.sh")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'export MACOS_THEME="tokyonight_storm"' })
  vim.cmd("silent write")
]])
local state = theme.state(ui)
ui.stop()
assert(state.theme == "tokyonight_storm", vim.inspect(state))
assert(state.applied == 1 and state.plugin_bg == 0x123456, vim.inspect(state))
LUA
}

test_theme_change_is_noticed_without_focus() {
  nvim_sandbox_driver <<'LUA'
local driver = dofile(vim.env.NVIM_SANDBOX .. "/ui.lua")
local theme = dofile(vim.env.NVIM_SANDBOX .. "/theme.lua")
local ui = theme.start()
local polling = ui.lua([[
  local intervals = {}
  vim.uv.walk(function(handle)
    if vim.uv.handle_get_type(handle) == "timer" and handle:get_repeat() >= 1000 then
      table.insert(intervals, handle:get_repeat())
    end
  end)
  return intervals
]])
-- Replace the file the way switch-theme.sh does.
local dir = vim.env.HOME .. "/.config/theme/"
vim.fn.writefile({ 'export MACOS_THEME="tokyonight_storm"' }, dir .. "current-theme.sh.tmp.1")
assert(vim.uv.fs_rename(dir .. "current-theme.sh.tmp.1", dir .. "current-theme.sh"))
driver.wait_for("the new theme", function()
  return theme.state(ui).theme == "tokyonight_storm"
end)
local state = theme.state(ui)
ui.stop()
assert(state.applied == 1 and state.plugin_bg == 0x123456, vim.inspect(state))
assert(#polling == 0, "timers that never stop: " .. vim.inspect(polling))
LUA
}

test_theme_state_is_read_from_xdg_config_home() {
  mkdir -p "$NVIM_SANDBOX/xdg/theme"
  print 'export MACOS_THEME="tokyonight_moon"' >"$theme_dir/current-theme.sh"
  print 'export MACOS_THEME="tokyonight_night"' >"$NVIM_SANDBOX/xdg/theme/current-theme.sh"
  nvim_sandbox_config -u "$NVIM_SANDBOX/dotfiles/src/neovim/init.lua" \
    --cmd "let \$XDG_CONFIG_HOME = '$NVIM_SANDBOX/xdg'" <<'LUA'
require("ui").setup_theme()
assert(vim.g.colors_name == "tokyonight_night", tostring(vim.g.colors_name))
LUA
}

test_the_default_theme_is_moon_and_for_light_day() {
  nvim_sandbox_config <<'LUA'
local ui = require("ui")
-- Without a file: a machine where `theme` has not run yet. "dark" and "light" are an old format.
for _, case in ipairs({
  { nil, "tokyonight_moon", "dark" },
  { "dark", "tokyonight_moon", "dark" },
  { "light", "tokyonight_day", "light" },
}) do
  local state, theme, background = unpack(case, 1, 3)
  vim.fn.delete(ui.theme_file)
  if state then
    vim.fn.writefile({ 'export MACOS_THEME="' .. state .. '"' }, ui.theme_file)
  end
  vim.cmd("highlight clear")
  vim.g.colors_name = nil
  ui.setup_theme()
  local got = tostring(vim.g.colors_name) .. " on " .. vim.o.background
  assert(got == theme .. " on " .. background, "for " .. tostring(state) .. ": " .. got)
end
LUA
}

# A theme family that exists only in the sandbox's dotfiles tree, and the real generator.
# Returns 77 when the generator cannot run.
add_madeup_theme() {
  if ! command -v jq >/dev/null; then
    skip "jq is not installed; generate-theme.sh needs it"
    return 77
  fi
  local tree="$NVIM_SANDBOX/dotfiles"
  mkdir -p "$tree/config" "$tree/src/theme/templates" "$tree/src/theme/madeup/one"
  cp "$DOTFILES_DIR/src/theme/generate-theme.sh" "$tree/src/theme/"
  cp "$DOTFILES_DIR/src/theme/templates/neovim.lua" "$tree/src/theme/templates/"
  cp "$DOTFILES_DIR/src/theme/tokyonight/day/colors.json" "$tree/src/theme/madeup/one/"
  print '{"families": {"madeup": {"variants": {"one": {"mode": "light"}}}}}' \
    >"$tree/config/themes.json"
  rm -f "$colors_dir/madeup_one.lua"
}

test_colorschemes_are_generated_from_the_dotfiles_directory() {
  add_madeup_theme || return $?
  nvim_sandbox_config <<'LUA'
vim.cmd("Theme madeup_one")
assert(vim.g.colors_name == "madeup_one", vim.fn.execute("messages"))
assert(vim.o.background == "light", "themes.json was not read")
LUA
}

test_an_empty_colorscheme_is_generated_again() {
  add_madeup_theme || return $?
  : >"$colors_dir/madeup_one.lua" # newer than the files it is made from
  nvim_sandbox_config <<'LUA'
local said = {}
vim.notify = function(message)
  table.insert(said, message)
end
vim.cmd("Theme madeup_one")
assert(vim.g.colors_name == "madeup_one", "loaded: " .. tostring(vim.g.colors_name))
assert(vim.deep_equal(said, { "Theme: madeup_one" }), vim.inspect(said))
LUA
}

test_an_unreadable_colorscheme_is_generated_again() {
  add_madeup_theme || return $?
  print 'error("not generated again")' >"$colors_dir/madeup_one.lua"
  chmod 000 "$colors_dir/madeup_one.lua"
  if [[ -r "$colors_dir/madeup_one.lua" ]]; then
    skip "this user can read every file"
    return 77
  fi
  nvim_sandbox_config <<'LUA'
vim.cmd("Theme madeup_one")
assert(vim.g.colors_name == "madeup_one", "loaded: " .. tostring(vim.g.colors_name))
LUA
}

# At startup and for :ReloadTheme, which take the theme from the theme file.
test_a_theme_that_cannot_be_generated_is_reported_with_the_reason() {
  add_madeup_theme || return $?
  # What the generator needs to start, and no jq, as on a machine that has just been set up.
  local bin="$NVIM_SANDBOX/no-jq" tool
  mkdir -p "$bin"
  for tool in zsh basename; do
    ln -sf "$(whence -p "$tool")" "$bin/$tool"
  done
  nvim_sandbox_config <<'LUA'
local said = {}
vim.notify = function(message, level)
  table.insert(said, { message, level })
end
vim.env.PATH = vim.env.NVIM_SANDBOX .. "/no-jq"
local ui = require("ui")
vim.fn.writefile({ 'export MACOS_THEME="madeup_one"' }, ui.theme_file)
ui.setup_theme()
assert(#said == 1, vim.inspect(said))
local message, level = unpack(said[1])
assert(message:find("madeup_one: [^\n]*jq is required"), message)
assert(level == vim.log.levels.WARN, "level " .. tostring(level))
assert(vim.g.colors_name == "tokyonight_moon", "loaded: " .. tostring(vim.g.colors_name))
LUA
}

test_broken_colors_are_reported_and_the_last_good_colorscheme_stays() {
  add_madeup_theme || return $?
  local colorscheme="$colors_dir/madeup_one.lua"
  print "vim.cmd('highlight clear'); vim.g.colors_name = 'madeup_one'" >"$colorscheme"
  touch -t 202001010000 "$colorscheme"
  print '{ not json' >"$NVIM_SANDBOX/dotfiles/src/theme/madeup/one/colors.json"
  nvim_sandbox_config <<'LUA'
local said = {}
vim.notify = function(message, level)
  table.insert(said, { message, level })
end
vim.cmd("Theme madeup_one")
assert(#said == 2 and said[2][1] == "Theme: madeup_one", vim.inspect(said))
local message, level = unpack(said[1])
assert(message:find("madeup/one/colors.json", 1, true), "it does not name the file: " .. message)
assert(message:find("parse error", 1, true), "it does not say what is wrong: " .. message)
assert(level == vim.log.levels.WARN, "level " .. tostring(level))
assert(vim.g.colors_name == "madeup_one", "loaded: " .. tostring(vim.g.colors_name))
LUA
}

test_an_empty_colorscheme_that_cannot_be_generated_is_not_used() {
  add_madeup_theme || return $? # for the generator, which fails for a theme it does not know
  : >"$colors_dir/nosuchfamily_one.lua"
  nvim_sandbox_config <<'LUA'
local said = {}
vim.notify = function(message)
  table.insert(said, message)
end
vim.cmd("Theme nosuchfamily_one")
assert(vim.deep_equal(said, { "Unknown theme: nosuchfamily_one" }), vim.inspect(said))
LUA
}

test_errors_in_callbacks_are_all_reported_with_a_traceback() {
  nvim_sandbox_config <<'LUA'
-- The messages differ only after the part that names the file.
local prefix = ("x"):rep(60)
for _, name in ipairs({ "first", "second" }) do
  vim.schedule_wrap(function()
    error(prefix .. name)
  end)()
end
vim.wait(100)
local messages = vim.fn.execute("messages")
assert(messages:find(prefix .. "first", 1, true), messages)
assert(messages:find(prefix .. "second", 1, true), messages)
assert(messages:find("stack traceback", 1, true), messages)
LUA
}

test_secret_files_leave_no_undo_history() {
  nvim_sandbox_config <<'LUA'
vim.fn.mkdir(".ssh", "p")
-- write_first is the command that writes the file for the first time.
local function undo_file_after_writing(name, write_first)
  if not write_first then
    vim.cmd.edit(name)
  end
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "old key" })
  vim.cmd("silent " .. (write_first or "write"))
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "new key" })
  vim.cmd("silent write")
  assert(vim.fn.expand("%") == name, "the buffer is " .. vim.fn.expand("%"))
  return vim.fn.filereadable(vim.fn.undofile(vim.api.nvim_buf_get_name(0))) == 1
end
vim.fn.writefile({ "already there" }, ".env.zsh")
for _, name in ipairs({ ".env", ".env.zsh", "api.env", ".ssh/config", "server.pem", "tls.key" }) do
  assert(not undo_file_after_writing(name), name .. " has an undo file")
end
assert(undo_file_after_writing("notes.txt"), "an ordinary file has no undo file")

-- A buffer can also become a secret file when it is written.
assert(not undo_file_after_writing(".env.local", "saveas .env.local"), "undo file after :saveas")
vim.cmd("enew")
assert(not undo_file_after_writing("new.pem", "write new.pem"), "undo file of an unnamed buffer")
vim.cmd("enew")
assert(undo_file_after_writing("new.txt", "write new.txt"), "an ordinary file has no undo file")

-- Neovim resolves the links in the name of a buffer, but not in the name that the event gets.
-- ~/Documents and /tmp are such links on a Mac.
vim.fn.mkdir("real")
assert(vim.uv.fs_symlink("real", "link"))
local link = vim.fn.getcwd() .. "/link/"
for name, command in pairs({ ["first.pem"] = "write", ["saved.pem"] = "saveas" }) do
  vim.cmd("enew")
  assert(
    not undo_file_after_writing(link .. name, command .. " " .. link .. name),
    "undo file after :" .. command .. " into a linked directory"
  )
end
LUA
}

test_a_copy_with_a_secret_name_leaves_the_undo_history_alone() {
  nvim_sandbox_config <<'LUA'
local function undo_steps_after_writing(copy)
  vim.cmd.edit(copy.of)
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "first" })
  vim.cmd("silent write")
  vim.cmd("silent " .. copy.command)
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "second" })
  vim.cmd("silent write")
  vim.cmd("bwipeout")
  vim.cmd.edit(copy.of)
  return #vim.fn.undotree().entries
end
vim.fn.mkdir("copies")
assert(vim.uv.fs_symlink("copies", "copies_link"))
for _, copy in ipairs({
  { of = "all.txt", command = "write copy.pem" },
  { of = "part.txt", command = "1,1write part.key" },
  { of = "linked.txt", command = "write " .. vim.fn.getcwd() .. "/copies_link/copy.pem" },
}) do
  local steps = undo_steps_after_writing(copy)
  assert(steps == 2, copy.command .. " left " .. steps .. " undo steps")
end
LUA
}

test_only_a_private_undo_directory_is_created() {
  nvim_sandbox_config <<'LUA'
local data = vim.fn.stdpath("data")
local undo = assert(vim.uv.fs_stat(data .. "/undo"), "no undo directory")
assert(undo.mode % 512 == 448, ("the undo directory has mode %o"):format(undo.mode % 512))
assert(vim.fn.isdirectory(data .. "/sessions") == 0, "a sessions directory that nothing uses")
LUA
}

test_words_can_be_added_without_the_private_repo() {
  nvim_sandbox_config <<'LUA'
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "qwertzuiop" })
vim.cmd("silent normal! zg")
local file = vim.fn.stdpath("data") .. "/spell/en.utf-8.add"
assert(vim.deep_equal(vim.fn.readfile(file), { "qwertzuiop" }), vim.o.spellfile)
LUA
}

test_words_go_to_the_private_repo_when_it_is_there() {
  mkdir -p "$NVIM_SANDBOX/dotfiles/.dotfiles.private/config/spell"
  nvim_sandbox_config <<'LUA'
local private = vim.env.DOTFILES .. "/.dotfiles.private/config/spell/en.utf-8.add"
assert(vim.o.spellfile == private, vim.o.spellfile)
LUA
  local rc=$?
  rm -rf "$NVIM_SANDBOX/dotfiles/.dotfiles.private"
  return $rc
}

test_text_is_shown_as_it_is() {
  nvim_sandbox_config <<'LUA'
assert(vim.o.conceallevel == 0, "conceallevel is " .. vim.o.conceallevel)
assert(vim.o.ambiwidth == "single", "ambiwidth is " .. vim.o.ambiwidth)
LUA
}

test_the_html_export_can_be_added() {
  nvim_sandbox_config <<'LUA'
vim.cmd("packadd nvim.tohtml")
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "exported text" })
vim.cmd("TOhtml page.html")
local page = table.concat(vim.fn.readfile("page.html"), "\n")
assert(page:find("<html", 1, true) and page:find("exported text", 1, true), page)
LUA
}

test_runtime_plugins_that_nothing_uses_stay_off() {
  nvim_sandbox_config <<'LUA'
-- plugins.lua also turns the archive plugins off, but it is empty in the sandbox.
for _, group in ipairs({ "gzip", "tar" }) do
  assert(vim.fn.exists("#" .. group) == 0, group .. " is loaded")
end
local spellfile = vim.api.nvim_get_autocmds({ event = "SpellFileMissing" })
assert(#spellfile == 0, "a missing spell file would be downloaded: " .. vim.inspect(spellfile))
LUA
}

run_test_functions
run_tests
