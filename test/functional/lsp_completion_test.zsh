#!/usr/bin/env zsh
# Diagnostics, hover, completion and the other language server features in the complete
# configuration, with the real servers for Python and Lua, and formatting with the real fixy.
#
# nvim_lsp_attach_test.zsh covers the setup of every server with stand-ins. This file shows that
# keys typed into a normal session reach a server and that its answer reaches the screen. All
# cases share one Neovim: starting the servers takes most of the time.

export TEST_DIR="${TEST_DIR:-${0:A:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_full.zsh"

describe "Language servers, completion and formatting"

nvim_full_setup || exit $?
trap nvim_full_cleanup EXIT

# lua_ls publishes nothing for a file outside a project.
mkdir "$NVIM_FULL_FILES/.git"
cp "$TEST_DIR"/fixtures/sample.{py,lua} "$NVIM_FULL_FILES/"
print -l 'def total(  x,y ,z  ):' '  return x+y+z' >"$NVIM_FULL_FILES/untidy.py"

export PYTHON_FORMATTER=""
for tool in yapf ruff black; do
  "$tool" --version &>/dev/null && PYTHON_FORMATTER="$tool" && break
done

# lua_ls needs seconds to read the Neovim runtime, so its file is opened first and used last.
nvim_full_run sample.lua <<'LUA'
child.lua([[
  -- The servers of the buffer that are ready, or nil
  function _G.servers()
    local names = vim.tbl_map(function(client)
      return client.name
    end, vim.lsp.get_clients({ bufnr = 0 }))
    return names[1] and table.concat(names, " ")
  end

  -- The code of the diagnostic on some text
  function _G.diagnosed(text)
    for _, item in ipairs(vim.diagnostic.get(0)) do
      local range = { item.lnum, item.col, item.end_lnum, item.end_col }
      if vim.api.nvim_buf_get_text(0, range[1], range[2], range[3], range[4], {})[1] == text then
        return item.code
      end
    end
  end

  -- The part of a floating window that matches a pattern
  function _G.float(pattern)
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_config(win).relative ~= "" then
        local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false)
        local match = table.concat(lines, "\n"):match(pattern)
        if match then
          return match
        end
      end
    end
  end

  -- The entry of the completion menu that starts with some text and comes from a source
  function _G.offered(text, source)
    local item = vim.iter(require("blink.cmp").get_items()):find(function(item)
      return item.source_id == source and vim.startswith(item.label, text)
    end)
    return item and item.label
  end

  function _G.on_line(pattern)
    return vim.api.nvim_get_current_line():match(pattern)
  end

  -- Instead of the picker, which would wait for a choice
  _G.choices = {}
  vim.ui.select = function(items, options)
    _G.choices = vim.tbl_map(options.format_item or tostring, items)
  end
]])

-- Without a server every case would time out, one after the other.
local function has_server(language)
  local names = child.wait_for("servers()")
  child.report(language .. "_servers", names)
  return names ~= "(timed out)"
end

if vim.fn.executable("pyright-langserver") == 1 then
  child.lua("vim.cmd.edit('sample.py')")
  if has_server("python") then
    child.report("python_diagnostic", child.wait_for("diagnosed('undefined_variable')"))

    child.lua([[vim.fn.search("class \\zsCalculator", "w")]])
    child.keys("K")
    child.report("hover", child.wait_for("float('A simple calculator class[^\\n]*')"))

    child.lua([[vim.fn.search("calc = \\zsCalculator", "w")]])
    child.keys("gd")
    child.report("definition", child.wait_for("on_line('^class.*')"))

    child.keys("Goos.pard")
    child.report("python_completion", child.wait_for("offered('pardir', 'lsp')"))
    child.keys("<Tab>")
    child.report("accepted", child.wait_for("on_line('os%.pardir$')"))

    child.keys("<Esc>ocalc.add(")
    child.report("signature", child.wait_for("float('amount: float')"))
    child.keys("<Esc>")
  end
end

child.lua("vim.cmd('enew!') vim.bo.filetype = 'python'")
child.keys("imain")
child.report("snippet", child.wait_for("offered('main', 'snippets')"))
child.keys("<CR>")
child.report("expanded", child.wait_for([[vim.fn.search("^if __name__", "nw") > 0
  and vim.fn.getline(1) .. " ... " .. vim.fn.getline("$")]]))
child.keys("<Esc><Esc>")

if vim.env.PYTHON_FORMATTER ~= "" then
  child.lua("vim.cmd('edit! untidy.py') vim.cmd('Format')")
  child.report("formatted", child.wait_for([[vim.fn.getline(1) ~= "def total(  x,y ,z  ):"
    and table.concat(vim.fn.getline(1, "$"), "|")]]))
end

if vim.fn.executable("lua-language-server") == 1 then
  child.lua("vim.cmd('edit! sample.lua')")
  if has_server("lua") then
    child.report("lua_diagnostic", child.wait_for("diagnosed('unknown_global')", 40000))

    child.lua([[vim.fn.search("\\<unknown_global", "w")]])
    child.keys("<F4>")
    child.report("code_action", child.wait_for([[vim.iter(choices):any(function(title)
      return title:find("unknown_global", 1, true) ~= nil
    end)]]))

    child.keys("Olocal set = vim.api.nvim_buf_set_li")
    child.report("lua_completion", child.wait_for("offered('nvim_buf_set_lines(', 'lsp') ~= nil"))
  end
end
LUA

if command -v pyright-langserver >/dev/null; then
  expect_fact "A Python file has Pyright and no other server" python_servers pyright
  expect_fact "An undefined name in Python is reported" python_diagnostic reportUndefinedVariable
  expect_fact "K shows the documentation of a class" hover "A simple calculator class for testing."
  expect_fact "gd goes to the definition" definition "class Calculator:"
  expect_fact "The menu offers what the Python server knows" python_completion pardir
  expect_fact "<Tab> accepts it" accepted os.pardir
  expect_fact "Typing a call shows its parameters" signature "amount: float"
else
  test_case "Python with a language server"
  skip "pyright-langserver is not installed"
fi

expect_fact "The menu offers a snippet of this repository" snippet main
expect_fact "<CR> expands it" expanded "def main(): ...     main()"

if [[ -n "$PYTHON_FORMATTER" ]]; then
  expect_fact ":Format formats a Python file" \
    formatted "def total(x, y, z):|    return x + y + z"
else
  test_case ":Format"
  skip "yapf, ruff and black are not installed"
fi

if command -v lua-language-server >/dev/null; then
  expect_fact "A Lua file has lua_ls and no other server" lua_servers lua_ls
  expect_fact "An undefined global in Lua is reported" lua_diagnostic undefined-global
  expect_fact "<F4> offers to fix it" code_action true
  expect_fact "The menu offers the functions of Neovim" lua_completion true
else
  test_case "Lua with a language server"
  skip "lua-language-server is not installed"
fi

run_tests
