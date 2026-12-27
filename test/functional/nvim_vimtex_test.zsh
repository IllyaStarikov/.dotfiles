#!/usr/bin/env zsh
# Checks plugins/vimtex.lua with the installed VimTeX: the compiler, PDF viewer, syntax and
# settings.

export TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_embed.zsh"

nvim_embed_setup vimtex || exit 77

# Stand-ins for macOS's `open` and for latexmk that record their arguments.
export OPEN_LOG="$TEST_TMP_DIR/open.log" LATEXMK_LOG="$TEST_TMP_DIR/latexmk.log"
mkdir -p "$TEST_TMP_DIR/bin"
print -r -- '#!/bin/sh
printf "[%s]" "$@" >"$OPEN_LOG"' >"$TEST_TMP_DIR/bin/open"
print -r -- '#!/bin/sh
printf "[%s]" "$@" >"$LATEXMK_LOG"' >"$TEST_TMP_DIR/bin/latexmk"
chmod +x "$TEST_TMP_DIR/bin/open" "$TEST_TMP_DIR/bin/latexmk"
export PATH="$TEST_TMP_DIR/bin:$PATH"

print -r -- '\documentclass{article}
\begin{document}
$\alpha$ see \ref{a}
\end{document}' >"$TEST_TMP_DIR/one.tex"
cp "$TEST_TMP_DIR/one.tex" "$TEST_TMP_DIR/two.tex"

# Lua that makes the child look like a Mac on which only the directories in the
# Lua table $1 exist, then loads the config.
mac_with() {
  print -r -- "
local child = embed.start({ 'vimtex' })
child.lua([[
  local directories, has, isdirectory = ..., vim.fn.has, vim.fn.isdirectory
  vim.fn.has = function(feature)
    return feature == 'mac' and 1 or has(feature)
  end
  vim.fn.isdirectory = function(path)
    if path:find('%.app\$') then
      return vim.list_contains(directories, path) and 1 or 0
    end
    return isdirectory(path)
  end
  require('plugins.vimtex').setup()
]], $1)"
}

test_skim_is_used_when_installed() {
  local app out
  for app in "/Applications/Skim.app" "$HOME/Applications/Skim.app"; do
    out="$({
      mac_with "{ '$app' }"
      print -r -- 'child.report("viewer", "vim.g.vimtex_view_method", "skim")'
    } | nvim_embed_run)"
    assert_equals "$out" "viewer=skim" "with $app" || return
  done
}

test_preview_opens_the_pdf_without_skim() {
  rm -f "$OPEN_LOG"
  local out="$({
    mac_with "{}"
    cat <<'LUA'
child.lua([[vim.cmd.edit(...)]], os.getenv("TEST_TMP_DIR") .. "/one.tex")
child.lua([[vim.cmd("call b:vimtex.viewer._start('/x/a b.pdf')")]])
child.wait_for([[vim.fn.getfsize(vim.env.OPEN_LOG) > 0]])
LUA
  } | nvim_embed_run)"
  assert_equals "$out" "" && assert_equals "$(<"$OPEN_LOG")" "[-a][Preview][/x/a b.pdf]"
}

test_zathura_accepts_its_command_line_on_linux() {
  export ZATHURA_LOG="$TEST_TMP_DIR/zathura.log"
  rm -f "$ZATHURA_LOG"
  # Like zathura, this stand-in opens nothing when it is given an option it does not have.
  cat >"$TEST_TMP_DIR/bin/zathura" <<'SH'
#!/bin/sh
while [ $# -gt 0 ]; do
  case "$1" in
    -[cdpwPflxb] | --synctex-forward | --synctex-pid | --mode) shift 2 ;;
    --fork) shift ;;
    -*) echo "unknown option $1" >"$ZATHURA_LOG"; exit 1 ;;
    *) echo "opened $1" >"$ZATHURA_LOG"; exit ;;
  esac
done
SH
  chmod +x "$TEST_TMP_DIR/bin/zathura"

  local out="$(nvim_embed_run <<'LUA'
local child = embed.start({ "vimtex" })
child.lua([[
  local has = vim.fn.has
  vim.fn.has = function(feature)
    return feature == "mac" and 0 or has(feature)
  end
  require("plugins.vimtex").setup()
  vim.cmd.edit(...)
]], os.getenv("TEST_TMP_DIR") .. "/one.tex")
child.report("viewer", "vim.g.vimtex_view_method", "zathura")
-- VimTeX passes the path relative to the current directory.
child.lua([[vim.cmd("call b:vimtex.viewer._start(getcwd() .. '/a b.pdf')")]])
child.wait_for([[vim.fn.getfsize(vim.env.ZATHURA_LOG) > 0]])
LUA
)"
  rm "$TEST_TMP_DIR/bin/zathura"
  assert_equals "$out" "viewer=zathura" &&
    assert_equals "$(<"$ZATHURA_LOG")" "opened a b.pdf"
}

test_every_buffer_gets_vimtex_syntax_and_conceal() {
  local out="$({
    mac_with "{}"
    cat <<'LUA'
for _, name in ipairs({ "one", "two" }) do
  child.lua([[vim.cmd.edit(...)]], os.getenv("TEST_TMP_DIR") .. "/" .. name .. ".tex")
  -- Column 3 of line 3 is inside \alpha.
  child.report(name .. " conceal", "vim.fn.synconcealed(3, 3)[1]", 1)
  child.report(
    name .. " group",
    [[vim.fn.synIDattr(vim.fn.synID(3, 3, 1), "name")]],
    "texCmdGreek"
  )
end
LUA
  } | nvim_embed_run)"
  assert_equals "$out" "one conceal=1
one group=texCmdGreek
two conceal=1
two group=texCmdGreek"
}

# Lua that loads the config where only the programs in the Lua list $1 can be run.
with_programs() {
  print -r -- "
local child = embed.start({ 'vimtex' })
child.lua([[
  local programs = ...
  vim.fn.executable = function(name)
    return vim.list_contains(programs, name) and 1 or 0
  end
  require('plugins.vimtex').setup()
]], $1)
print(child.lua('return vim.g.vimtex_compiler_latexmk.executable'))"
}

test_latexmk_from_path_comes_first() {
  local mactex="/Library/TeX/texbin/latexmk"
  assert_equals "$(with_programs "{ 'latexmk', '$mactex' }" | nvim_embed_run)" "latexmk" &&
    assert_equals "$(with_programs "{ '$mactex' }" | nvim_embed_run)" "$mactex" &&
    assert_equals "$(with_programs "{}" | nvim_embed_run)" "latexmk"
}

test_vimtex_accepts_latexmk_from_path() {
  local out="$({
    mac_with "{}"
    cat <<'LUA'
child.lua([[vim.cmd.edit(...)]], os.getenv("TEST_TMP_DIR") .. "/one.tex")
child.report("enabled", "vim.fn.eval('b:vimtex.compiler.enabled')", true)
print(child.lua([[return vim.fn.exepath(vim.fn.eval("b:vimtex.compiler.executable"))]]))
LUA
  } | nvim_embed_run)"
  assert_equals "$out" "enabled=true"$'\n'"$TEST_TMP_DIR/bin/latexmk"
}

test_a_build_does_not_enable_shell_escape() {
  rm -f "$LATEXMK_LOG"
  local out="$({
    mac_with "{}"
    cat <<'LUA'
child.lua([[vim.cmd.edit(...)]], os.getenv("TEST_TMP_DIR") .. "/one.tex")
child.lua([[vim.cmd("VimtexCompile")]])
child.wait_for([[vim.fn.getfsize(vim.env.LATEXMK_LOG) > 0]])
LUA
  } | nvim_embed_run)"
  assert_equals "$out" "" &&
    assert_contains "$(<"$LATEXMK_LOG")" "[-synctex=1]" &&
    assert_not_contains "$(<"$LATEXMK_LOG")" "shell-escape"
}

test_vimtex_reads_every_setting() {
  local out="$(nvim_embed_run <<'LUA'
local child = embed.start({ "vimtex" })
child.lua([[
  local function settings()
    return vim.fn.getcompletion("g:vimtex_", "var")
  end
  local before = settings()
  require("plugins.vimtex").setup()

  local root, code = vim.env.NVIM_TEST_DATA .. "/lazy/vimtex", {}
  for _, dir in ipairs({ "autoload", "ftplugin", "plugin", "syntax" }) do
    for _, file in ipairs(vim.fn.globpath(root .. "/" .. dir, "**/*.vim", false, true)) do
      vim.list_extend(code, vim.fn.readfile(file))
    end
  end
  code = table.concat(code, "\n")

  _G.checked, _G.unread = 0, {}
  for _, name in ipairs(settings()) do
    name = name:gsub("^g:", "")
    if not vim.list_contains(before, "g:" .. name) then
      _G.checked = _G.checked + 1
      -- VimTeX puts this name together from the method.
      local options = name == "vimtex_compiler_" .. vim.g.vimtex_compiler_method
      if not options and not code:find(name .. "%f[^%w_]") then
        table.insert(_G.unread, name)
      end
    end
  end
]])
print("any checked: " .. tostring(child.lua("return _G.checked > 0")))
print("unread: " .. child.lua([[return table.concat(_G.unread, " ")]]))
LUA
)"
  assert_equals "$out" $'any checked: true\nunread: '
}

test_opening_a_tex_file_changes_only_that_buffer() {
  local out="$({
    mac_with "{}"
    cat <<'LUA'
child.lua([[
  local function global_options()
    local values = {}
    for name, info in pairs(vim.api.nvim_get_all_options_info()) do
      if info.scope == "global" then
        values[name] = vim.api.nvim_get_option_value(name, { scope = "global" })
      end
    end
    return values
  end
  local before = global_options()
  vim.cmd.edit(...)
  _G.changed = {}
  for name, value in vim.spairs(global_options()) do
    if value ~= before[name] and name ~= "suffixes" then -- VimTeX extends that one itself
      table.insert(_G.changed, name)
    end
  end

  -- A command of VimTeX's own exists only in TeX buffers. The same name defined for all buffers
  -- would hide its absence elsewhere.
  _G.shadowed = {}
  local own = vim.api.nvim_buf_get_commands(0, {})
  for name in vim.spairs(vim.api.nvim_get_commands({})) do
    if own[name] then
      table.insert(_G.shadowed, name)
    end
  end
]], os.getenv("TEST_TMP_DIR") .. "/one.tex")
print("options: " .. child.lua([[return table.concat(_G.changed, " ")]]))
print("commands: " .. child.lua([[return table.concat(_G.shadowed, " ")]]))
print("folds open: " .. tostring(child.lua([[return vim.wo.foldlevel == 99]])))
LUA
  } | nvim_embed_run)"
  assert_equals "$out" $'options: \ncommands: \nfolds open: true'
}

run_test_functions
run_tests
