#!/usr/bin/env zsh
# Drives Tab, Shift-Tab, Enter and the Ctrl keys for snippets through plugins/completion.lua,
# plugins/snippets.lua and LuaSnip.

source "${0:A:h:h}/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_embed.zsh"

nvim_embed_setup blink.cmp LuaSnip nvim-treesitter || exit 77

readonly START="$TEST_TMP_DIR/completion_start.lua"
cat >"$START" <<'LUA'
-- A child with completion and the repo's snippets, as on a normal start.
return function(embed)
  local child = embed.start({ "nvim-treesitter", "LuaSnip", "blink.cmp" })
  child.lua([[
    vim.api.nvim_create_autocmd("FileType", {
      callback = function(args)
        pcall(vim.treesitter.start, args.buf)
      end,
    })
    vim.g.tex_flavor = "latex" -- VimTeX makes every .tex file "tex"
    require("plugins.snippets").setup()
    -- The installed matcher is used as it is: a test must not download one.
    local no_download = { fuzzy = { prebuilt_binaries = { download = false } } }
    require("blink.cmp").setup(
      vim.tbl_deep_extend("force", require("plugins.completion"), no_download)
    )

    -- The line for which completion last ran, whether or not it had items.
    local list = require("blink.cmp.completion.list")
    local show = list.show
    list.show = function(context, ...)
      show(context, ...)
      _G.completed = context.line
    end
    _G.menu = require("blink.cmp").is_visible
    function _G.cursor()
      return vim.api.nvim_win_get_cursor(0)
    end
  ]])
  -- Setup finishes in a callback, after the matcher has been checked.
  child.wait_for([[package.loaded["blink.cmp.completion"] ~= nil]])

  --- Type `text` into a new buffer and wait for its completion. `before` and `after` are
  --- already on the line, around the cursor.
  function child.type_in(filename, text, before, after)
    before, after = before or "", after or ""
    child.lua(
      [[
        local filename, line, col = ...
        _G.completed = nil
        vim.cmd.edit(filename)
        vim.api.nvim_set_current_line(line)
        vim.api.nvim_win_set_cursor(0, { 1, col })
      ]],
      filename,
      before .. after,
      #before
    )
    child.keys("i" .. text)
    child.wait_for(("_G.completed == %q"):format(before .. text .. after))
  end

  --- Whether the menu offers a snippet for the text that was typed last.
  function child.report_snippets(label, expected)
    local offers = [[vim.iter(require("blink.cmp").get_items()):any(function(item)
      return item.source_id == "snippets"
    end)]]
    child.report(label, offers, expected)
  end

  function child.expand(body)
    child.keys("i")
    child.wait_for([[vim.fn.mode() == "i"]])
    child.lua([[require("luasnip").lsp_expand(...)]], body)
    child.wait_for([[vim.fn.mode() == "s"]])
  end

  --- Close the menu, so that the next key is not taken by it.
  function child.close_menu()
    child.lua([[require("blink.cmp").hide()]])
    child.wait_for("not menu()")
  end
  return child
end
LUA

run() {
  {
    print -r -- "local child = dofile([[$START]])(embed)"
    cat
    print -r -- "child.stop()"
  } | nvim_embed_run
}

test_tab_jumps_through_a_snippet() {
  local out="$(run <<'LUA'
child.lua([[vim.cmd.edit("a.js")]])
child.expand("foo(${1:aaa}, ${2:bbb})$0")
child.keys("<Tab>")
child.report("select-mode tab", "cursor()", { 1, 9 })
child.keys("<S-Tab>")
child.report("shift-tab", "cursor()", { 1, 4 })
child.keys("x")
child.wait_for([[_G.completed == "foo(x, bbb)"]])
child.close_menu()
child.keys("<Tab>")
child.report("insert-mode tab", "cursor()", { 1, 7 })
child.keys("y")
child.report("text", "text()", "foo(x, y)")
LUA
)"
  assert_equals "$out" 'select-mode tab=[1,9]
shift-tab=[1,4]
insert-mode tab=[1,7]
text=foo(x, y)'
}

test_tab_outside_an_unfinished_snippet_indents() {
  local out="$(run <<'LUA'
child.lua([[vim.cmd.edit("a.js") vim.bo.expandtab = true vim.bo.shiftwidth = 2]])
child.expand("bar(${1:aaa}, ${2:bbb})$0")
child.keys("<Esc>Goxx")
child.wait_for([[_G.completed == "xx"]])
child.close_menu()
child.keys("<Tab>")
child.wait_for([[text() ~= "bar(aaa, bbb)|xx" or cursor()[1] ~= 2]])
child.report("line", "cursor()[1]", 2)
child.report("indented", [[text():match("^bar%(aaa, bbb%)|xx%s+$") ~= nil]], true)
LUA
)"
  assert_equals "$out" $'line=2\nindented=true'
}

# Neovim comes with a parser for C, so that this one runs without the installed parsers.
test_enter_in_a_c_comment_or_string_is_a_newline() {
  local out="$(run <<'LUA'
child.type_in("a.c", "// show this for")
child.keys("<CR>")
child.report("comment", "text()", "// show this for|// ")
child.keys("<Esc>")
child.type_in("b.c", "run the for", 'char *x = "', '";')
child.keys("<CR>")
child.report("string", "text()", 'char *x = "run the for|";')
LUA
)"
  assert_equals "$out" "comment=// show this for|//${:- }
string=char *x = \"run the for|\";"
}

test_enter_in_a_comment_or_string_is_a_newline() {
  local parser
  for parser in python bash html javascript; do
    [[ -e "$NVIM_TEST_DATA/site/parser/$parser.so" ]] && continue
    skip "treesitter parser $parser is not installed"
    return 77
  done

  local out="$(run <<'LUA'
child.type_in("a.py", "# run the test")
child.keys("<CR>")
child.report("python comment", "text()", "# run the test|")
child.keys("<Esc>")
child.type_in("b.py", "run the test", "x = '", "'")
child.keys("<CR>")
child.report("python string", "text()", "x = 'run the test|'")
child.keys("<Esc>")
child.type_in("c.sh", "# show this if")
child.keys("<CR>")
child.report("shell comment", "text()", "# show this if|# ")
child.keys("<Esc>")
child.type_in("d.html", "// send the form", "<script>", "</script>")
child.keys("<CR>")
child.report("embedded comment", "vim.fn.getline(1)", "<script>// send the form")
LUA
)"
  # ${:- } is a space. A plain one would end the line, which the linters reject.
  assert_equals "$out" "python comment=# run the test|
python string=x = 'run the test|'
shell comment=# show this if|#${:- }
embedded comment=<script>// send the form"
}

test_enter_on_a_code_line_still_expands_a_snippet() {
  local out="$(run <<'LUA'
child.type_in("a.py", "test")
child.wait_for("menu()")
child.keys("<CR>")
child.report("code", "vim.fn.getline(1)", "def test_name():")
child.keys("<Esc>")
child.type_in("b.py", "test", "x = f'{", "}'")
child.wait_for("menu()")
child.report("interpolation", [[require("blink.cmp").get_selected_item().source_id]], "snippets")
LUA
)"
  assert_equals "$out" $'code=def test_name():\ninterpolation=snippets'
}

# To the parser, every word of a YAML file is a string.
test_yaml_values_get_snippets_and_comments_do_not() {
  if [[ ! -e "$NVIM_TEST_DATA/site/parser/yaml.so" ]]; then
    skip "treesitter parser yaml is not installed"
    return 77
  fi

  local out="$(run <<'LUA'
child.lua([[
  local luasnip = require("luasnip")
  luasnip.add_snippets("yaml", { luasnip.parser.parse_snippet("deployment", "kind: Deployment") })
]])
child.type_in("a.yaml", "deploy")
child.report_snippets("word", true)
child.keys("<Esc>")
child.type_in("b.yaml", "- deploy")
child.report_snippets("list item", true)
child.keys("<Esc>")
child.type_in("c.yaml", "# deploy")
child.report_snippets("comment", false)
LUA
)"
  assert_equals "$out" $'word=true\nlist item=true\ncomment=false'
}

# "dev" is a trigger of the docker-compose snippets, and a value that ends many lines.
test_enter_ends_a_yaml_value_and_tab_expands_a_snippet() {
  if [[ ! -e "$NVIM_TEST_DATA/site/parser/yaml.so" ]]; then
    skip "treesitter parser yaml is not installed"
    return 77
  fi

  local out="$(run <<'LUA'
child.lua([[
  local luasnip = require("luasnip")
  luasnip.add_snippets("yaml", { luasnip.parser.parse_snippet("dev", "devices: ${1:value}") })
]])
for file, line in vim.spairs({ ["a.yaml"] = "environment: dev", ["b.yaml"] = 'name: "to dev' }) do
  child.type_in(file, line)
  child.wait_for("menu()")
  child.report("selected", [[require("blink.cmp").get_selected_item().source_id]], "snippets")
  child.keys("<CR>")
  child.wait_for(("text() ~= %q"):format(line))
  child.report(file, "vim.fn.getline(1)", line)
  child.keys("<Esc>")
end
child.type_in("c.yaml", "environment: dev")
child.wait_for("menu()")
child.keys("<Tab>")
child.report("tab", "text()", "environment: devices: value")
LUA
)"
  assert_equals "$out" 'selected=snippets
a.yaml=environment: dev
selected=snippets
b.yaml=name: "to dev
tab=environment: devices: value'
}

test_enter_in_tex_prose_is_a_newline() {
  local out="$(run <<'LUA'
for file, line in vim.spairs({ ["a.tex"] = "we did it", ["b.tex"] = "the final sum" }) do
  child.type_in(file, line)
  child.wait_for("menu()")
  child.keys("<CR>")
  child.wait_for(("text() ~= %q"):format(line))
  child.report(file, "text()", line .. "|")
  child.keys("<Esc>")
end
LUA
)"
  assert_equals "$out" $'a.tex=we did it|\nb.tex=the final sum|'
}

test_tex_snippets_expand_when_chosen() {
  local out="$(run <<'LUA'
child.type_in("a.tex", "it")
child.wait_for("menu()")
child.keys("<Tab>")
child.report("tab", [[vim.fn.getline(1)]], "\\textit{}")
child.keys("<Esc>")
child.type_in("b.tex", "it")
child.wait_for("menu()")
-- Move off the first entry and back to it: an explicit choice.
child.keys("<C-n>")
child.wait_for([[require("blink.cmp").get_selected_item_idx() ~= 1]])
child.keys("<C-p>")
child.wait_for([[require("blink.cmp").get_selected_item_idx() == 1]])
child.keys("<CR>")
child.report("enter", [[vim.fn.getline(1)]], "\\textit{}")
LUA
)"
  assert_equals "$out" 'tab=\textit{}
enter=\textit{}'
}

test_snippet_keys_keep_their_meaning_in_plain_text() {
  local out="$(run <<'LUA'
child.type_in("a.txt", "abc")
child.close_menu()
-- The key and the text after it arrive together, as when a macro runs.
child.keys("<C-h>x")
child.report("ctrl-h", "text()", "abx")
child.keys("<C-j>y")
child.report("ctrl-j", "text()", "abx|y")
child.keys("<C-l>z")
child.report("ctrl-l", "text()", "abx|yz")
LUA
)"
  assert_equals "$out" $'ctrl-h=abx\nctrl-j=abx|y\nctrl-l=abx|yz'
}

test_snippet_keys_leave_a_snippet_on_another_line_alone() {
  local out="$(run <<'LUA'
local snippet = "raise ValueError('message')"
for number, case in ipairs({
  { "<C-l>", "|abcz" },
  { "<C-h>", "|abz" },
  { "<C-j>", "|abc|z" },
  { "<C-k>e:", "|abc\u{eb}z" }, -- a digraph, as there is no server with signature help
}) do
  local keys, expected = unpack(case)
  child.type_in(number .. ".py", "raise")
  child.keys("<C-l>")
  child.wait_for([[require("luasnip").choice_active()]])
  child.keys("<Esc>Goabc")
  child.wait_for([[_G.completed == "abc"]])
  child.keys(keys .. "z")
  child.report(keys, "text()", snippet .. expected)
  child.keys("<Esc>")
end
LUA
)"
  assert_equals "$out" "<C-l>=raise ValueError('message')|abcz
<C-h>=raise ValueError('message')|abz
<C-j>=raise ValueError('message')|abc|z
<C-k>e:=raise ValueError('message')|abc"$'\u00eb'"z"
}

test_snippet_choices_go_forward_and_back() {
  local out="$(run <<'LUA'
child.type_in("a.py", "raise")
child.keys("<C-l>")
child.wait_for([[require("luasnip").choice_active()]])
child.report("first", "text()", "raise ValueError('message')")
child.keys("<C-j>")
child.report("ctrl-j", "text()", "raise TypeError('message')")
child.keys("<C-k>")
child.report("ctrl-k", "text()", "raise ValueError('message')")
LUA
)"
  assert_equals "$out" "first=raise ValueError('message')
ctrl-j=raise TypeError('message')
ctrl-k=raise ValueError('message')"
}

test_ctrl_k_starts_a_digraph_without_a_server() {
  local out="$(run <<'LUA'
child.type_in("a.txt", "abc")
child.close_menu()
child.keys("<C-k>e:")
child.report("text", "text()", "abc\u{eb}")
LUA
)"
  assert_equals "$out" $'text=abc\u00eb'
}

test_ctrl_k_toggles_signature_help_of_a_server() {
  local out="$(run <<'LUA'
child.lua([[
  vim.cmd.edit("a.txt")
  local replies = {
    initialize = { capabilities = { signatureHelpProvider = vim.empty_dict() } },
    ["textDocument/signatureHelp"] = { signatures = { { label = "f(a, b)" } } },
  }
  vim.lsp.start({
    name = "stand-in",
    cmd = function()
      return {
        request = function(method, _, reply)
          vim.schedule(function()
            reply(nil, replies[method])
          end)
          return true, 1
        end,
        notify = function() end,
        is_closing = function() end,
        terminate = function() end,
      }
    end,
  })
]])
child.wait_for([[#vim.lsp.get_clients({ bufnr = 0, method = "textDocument/signatureHelp" }) == 1]])
child.keys("if(")
child.wait_for([[_G.text() == "f("]])
child.keys("<C-k>")
child.report("shown", [[require("blink.cmp").is_signature_visible()]], true)
child.keys("<C-k>")
child.report("shown", [[require("blink.cmp").is_signature_visible()]], false)
child.report("text", "text()", "f(")
LUA
)"
  assert_equals "$out" $'shown=true\nshown=false\ntext=f('
}

test_ctrl_h_jumps_back_in_a_snippet() {
  local out="$(run <<'LUA'
child.lua([[vim.cmd.edit("a.js")]])
child.expand("foo(${1:aaa}, ${2:bbb})$0")
child.keys("<C-l>")
child.report("ctrl-l", "cursor()", { 1, 9 })
child.keys("<C-h>")
child.report("ctrl-h", "cursor()", { 1, 4 })
child.report("text", "text()", "foo(aaa, bbb)")
LUA
)"
  assert_equals "$out" $'ctrl-l=[1,9]\nctrl-h=[1,4]\ntext=foo(aaa, bbb)'
}

run_test_functions
run_tests
