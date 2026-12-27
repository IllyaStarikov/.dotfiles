#!/usr/bin/env zsh
# Expands the snippets in src/neovim/snippets/*.lua and checks the text they insert.
#
# Each case runs in its own `nvim --clean` with only LuaSnip on the runtimepath, so the
# result depends on the snippet files and not on the rest of the configuration.

TEST_DIR="${0:A:h:h:h}"
DOTFILES_DIR="${TEST_DIR:h}"

source "${TEST_DIR}/lib/test_helpers.zsh"
source "${TEST_DIR}/lib/nvim_embed.zsh"

export SNIPPETS_DIR="${DOTFILES_DIR}/src/neovim/snippets"

# The pyenv shim depends on HOME, so resolve the interpreter behind it now.
export PYTHON=""
for candidate in python3 /usr/bin/python3; do
  PYTHON="$("$candidate" -c 'import sys; print(sys.executable)' 2>/dev/null)" && break
done

nvim_embed_setup LuaSnip blink.cmp || exit 77
export PLUGIN_ROOT="$NVIM_TEST_DATA/lazy"

SANDBOX="$(mktemp -d "$TEST_TMP_DIR/snippet_expansion.XXXXXX")" || exit 1
trap 'rm -rf "$SANDBOX"' EXIT

cat >"$SANDBOX/harness.lua" <<'LUA'
local plugins, snippets_dir, case_file = vim.env.PLUGIN_ROOT, vim.env.SNIPPETS_DIR, vim.env.CASE
vim.opt.rtp:prepend(plugins .. "/LuaSnip")
vim.o.virtualedit = "onemore" -- lets the cursor sit after the trigger outside insert mode
vim.o.swapfile = false

local H = { ls = require("luasnip"), dir = snippets_dir, plugins = plugins }
require("luasnip.loaders.from_lua").load({ paths = { snippets_dir } })

function H.lines()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

-- Open an empty buffer called `name` ("" for an unnamed one) with `text` typed into it.
function H.type(ft, name, text)
  vim.cmd("enew!")
  if name ~= "" then
    vim.api.nvim_buf_set_name(0, vim.env.HOME .. "/" .. name)
  end
  vim.bo.filetype = ft
  vim.bo.expandtab = true
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { text })
  vim.api.nvim_win_set_cursor(0, { 1, #text })
end

-- Expand the trigger at the end of `text`. `choice` picks a later option of the first node.
function H.expand(ft, name, text, choice)
  H.type(ft, name, text)
  assert(H.ls.expand(), ("%q does not expand in filetype %s"):format(text, ft))
  for _ = 2, choice or 1 do
    H.ls.change_choice(1)
  end
  return H.lines()
end

-- Accept `label` through blink.cmp's LuaSnip source; `from` is where the keyword starts.
function H.blink_accept(label, from)
  local source = require("blink.cmp.sources.snippets.luasnip").new({})
  local line = vim.api.nvim_get_current_line()
  local cursor = vim.api.nvim_win_get_cursor(0)
  local ctx = {
    line = line,
    cursor = cursor,
    get_line = function()
      return line
    end,
    get_cursor = function()
      return vim.api.nvim_win_get_cursor(0)
    end,
  }
  local found
  source:get_completions(ctx, function(result)
    for _, item in ipairs(result.items) do
      if item.label == label then
        found = item
      end
    end
  end)
  if not found then
    return nil
  end
  local row = cursor[1] - 1
  found.cursor_column = cursor[2]
  found.textEdit = {
    newText = label,
    range = {
      start = { line = row, character = from },
      ["end"] = { line = row, character = cursor[2] },
    },
  }
  source:execute(ctx, found)
  return H.lines()
end

function H.eq(actual, expected, what)
  if not vim.deep_equal(actual, expected) then
    error(("%s: expected %s, got %s"):format(what, vim.inspect(expected), vim.inspect(actual)), 0)
  end
end

local ok, err = xpcall(function()
  assert(loadfile(case_file))(H)
end, function(e)
  return type(e) == "string" and e or vim.inspect(e)
end)
io.stdout:write(ok and "CASE_OK\n" or ("CASE_FAILED " .. err .. "\n"))
vim.cmd(ok and "qall!" or "cquit 1")
LUA

# Run the Lua chunk on stdin with the harness table as its argument.
run_case() {
  local out rc=0
  cat >"$SANDBOX/case.lua"
  out="$(CASE="$SANDBOX/case.lua" timeout 30 nvim --clean --headless -i NONE -n \
    -c "luafile $SANDBOX/harness.lua" 2>&1)" || rc=$?
  if (( rc != 0 )) || [[ "$out" != *CASE_OK* ]]; then
    fail "exit $rc: $out"
  fi
}

# ============================================================================
# Choices
# ============================================================================

# LuaSnip changes a choice only while the cursor is at a stop inside it, so an alternative without
# one ends the choice, or is never entered at all.
test_every_alternative_of_a_choice_holds_the_cursor() {
  run_case <<'LUA'
local H = ...
local types = require("luasnip.util.types")
local count, stuck = 0, {}
local function visit(node, where)
  for n, alternative in ipairs(node.choices or {}) do
    count = count + 1
    if alternative.type == types.snippetNode and #alternative.insert_nodes == 0 then
      table.insert(stuck, ("%s, alternative %d"):format(where, n))
    end
    visit(alternative, where)
  end
  for _, child in ipairs(node.nodes or {}) do
    visit(child, where)
  end
end
for file in vim.fs.dir(H.dir) do
  local ft = file:match("^(.+)%.lua$")
  for _, snip in ipairs(ft and H.ls.get_snippets(ft) or {}) do
    visit(snip, ("%s: %q"):format(file, snip.trigger))
  end
end
assert(count > 100, "only " .. count .. " alternatives were checked")
H.eq(stuck, {}, "alternatives without a stop")
LUA
}

# ============================================================================
# Names taken from the file
# ============================================================================

test_class_name_comes_from_the_file_name() {
  run_case <<'LUA'
local H = ...
H.eq(H.expand("java", "fooBar.java", "class")[1], "public class FooBar {", "java class")
H.eq(H.expand("javascript", "fooBar.js", "rfc")[1], "const FooBar = () => {", "rfc")
local rfce = H.expand("javascript", "fooBar2.js", "rfce")
H.eq(rfce[1], "const FooBar2 = () => {", "rfce")
H.eq(rfce[#rfce], "export default FooBar2", "rfce export")
local class = H.expand("python", "my_class.py", "class")
H.eq(class[1], "class MyClass:", "python class")
for n, line in ipairs(class) do
  assert(not line:match("^%s+$"), "python class: line " .. n .. " is only whitespace")
end
LUA
}

test_class_name_default_in_an_unnamed_buffer() {
  run_case <<'LUA'
local H = ...
H.eq(H.expand("java", "", "class")[1], "public class Main {", "java class")
H.eq(H.expand("java", "", "ctor")[1], "public Main() {", "java ctor")
H.eq(H.expand("javascript", "", "rfc")[1], "const Component = () => {", "rfc")
H.eq(H.expand("python", "", "class")[1], "class Class:", "python class")
H.eq(H.expand("cpp", "", "cppfile")[1], '#include "untitled.h"', "cppfile")
LUA
}

test_class_name_is_an_editable_placeholder() {
  run_case <<'LUA'
local H = ...
H.expand("python", "widget.py", "class")
local node = H.ls.session.current_nodes[vim.api.nvim_get_current_buf()]
H.eq(node:get_text(), { "Widget" }, "the first placeholder")
LUA
}

# ============================================================================
# JavaScript
# ============================================================================

test_javascript_functions_are_declarations() {
  run_case <<'LUA'
local H = ...
H.eq(H.expand("javascript", "", "fn")[1], "function name() {", "fn")
H.eq(H.expand("javascript", "", "fn", 2)[1], "async function name() {", "fn, choice 2")
H.eq(H.expand("javascript", "", "async")[1], "async function name() {", "async")
H.eq(H.expand("javascript", "", "async", 2)[1], "async () => {", "async, choice 2")
H.eq(H.expand("javascript", "", "af")[1], "const name = () => {}", "af")
LUA
}

test_javascript_arrow_function_can_be_async() {
  run_case <<'LUA'
local H = ...
H.expand("javascript", "", "af")
H.ls.jump(1)
H.ls.change_choice(1)
H.eq(H.lines()[1], "const name = async () => {}", "af, async")
LUA
}

test_javascript_expansions_parse() {
  if ! command -v node >/dev/null 2>&1; then
    skip "node is not installed"
    return
  fi
  run_case <<'LUA'
local H = ...
for _, case in ipairs({ { "fn", 1 }, { "fn", 2 }, { "async", 1 }, { "async", 2 }, { "af", 1 } }) do
  local file = ("%s/%s_%d.js"):format(vim.env.HOME, case[1], case[2])
  vim.fn.writefile(H.expand("javascript", "", case[1], case[2]), file)
  local result = vim.system({ "node", "--check", file }, { text = true }):wait()
  assert(result.code == 0, case[1] .. " choice " .. case[2] .. ": " .. result.stderr)
end
LUA
}

# ============================================================================
# TypeScript
# ============================================================================

test_typescript_declarations_expand() {
  run_case <<'LUA'
local H = ...
for _, ft in ipairs({ "typescript", "typescriptreact" }) do
  local interface = { "interface Name {", "  property: type", "}" }
  H.eq(H.expand(ft, "", "int"), interface, ft .. " int")
  H.eq(H.expand(ft, "", "type"), { "type Name = string" }, ft .. " type")
end
LUA
}

test_typescript_declarations_are_offered_only_in_typescript() {
  run_case <<'LUA'
local H = ...
-- Load the snippets again the way the configuration does, with its related filetypes. LuaSnip's
-- plugin file loads them when a buffer gets its filetype.
H.ls.cleanup()
vim.cmd.runtime("plugin/luasnip.lua")
package.path = package.path .. ";" .. vim.fs.dirname(H.dir) .. "/?.lua"
require("plugins.snippets").setup()
for ft, expected in vim.spairs({
  javascript = { fn = 1 },
  javascriptreact = { fn = 1 },
  typescript = { fn = 1, int = 1, type = 1 },
  typescriptreact = { fn = 1, int = 1, type = 1 },
}) do
  H.type(ft, "", "")
  local count = {}
  for _, source in ipairs(H.ls.get_snippet_filetypes()) do
    for _, snip in ipairs(H.ls.get_snippets(source)) do
      if vim.list_contains({ "fn", "int", "type" }, snip.trigger) then
        count[snip.trigger] = (count[snip.trigger] or 0) + 1
      end
    end
  end
  H.eq(count, expected, ft)
end
LUA
}

test_saving_the_typescript_file_updates_tsx() {
  # Copy the files, not the directory: it can be a link, and the original would be edited.
  mkdir -p "$HOME/edited_snippets"
  cp "$SNIPPETS_DIR"/*.lua "$HOME/edited_snippets"
  run_case <<'LUA'
local H = ...
local dir = vim.env.HOME .. "/edited_snippets"
H.ls.cleanup()
require("luasnip.loaders.from_lua").load({ paths = { dir } })
H.eq(H.expand("typescriptreact", "", "type"), { "type Name = string" }, "before")
vim.cmd.edit(dir .. "/typescript.lua")
vim.cmd([[%s/"string"/"unknown"/]])
vim.cmd.write()
H.eq(H.expand("typescriptreact", "", "type"), { "type Name = unknown" }, "after")
LUA
}

# ============================================================================
# C and C++
# ============================================================================

test_c_assert_is_a_single_statement() {
  run_case <<'LUA'
local H = ...
H.eq(H.expand("c", "", "assert"), { "assert(condition);" }, "assert")
LUA
}

test_cpp_container_choices_are_qualified() {
  run_case <<'LUA'
local H = ...
H.expand("cpp", "", "container")
H.ls.jump(1)
H.ls.change_choice(1)
H.eq(H.lines(), { "std::vector<std::pair<int, int>> container;" }, "container, pair")
H.ls.change_choice(1)
local tuple = "std::vector<std::tuple<int, float, std::string>> container;"
H.eq(H.lines(), { tuple }, "container, tuple")
LUA
}

test_cpp_arrays_are_qualified() {
  run_case <<'LUA'
local H = ...
H.eq(H.expand("cpp", "", "array"), { "std::array<Type, Size> name;" }, "array")
local count = 0
for _, snip in ipairs(H.ls.get_snippets("cpp")) do
  count = count + 1
  local text = table.concat(H.expand("cpp", "", snip.trigger), "\n")
  assert(not text:find("%f[%w]target%f[%W]"), snip.trigger .. " inserts the word target")
end
assert(count > 0, "no C++ snippets are registered")
LUA
}

# ============================================================================
# Java
# ============================================================================

test_java_bodies_are_indented_by_two_spaces() {
  run_case <<'LUA'
local H = ...
H.eq(H.expand("java", "", "if"), { "if (condition) {", "  ", "}" }, "if")
H.eq(H.expand("java", "", "method"), { "public void methodName() {", "  ", "}" }, "method")
H.eq(H.expand("java", "", "switch"), {
  "switch (variable) {",
  "  case value:",
  "    ",
  "    break;",
  "  default:",
  "    ",
  "}",
}, "switch")
local count = 0
for _, snip in ipairs(H.ls.get_snippets("java")) do
  local lines = H.expand("java", "", snip.trigger)
  -- The line after an opening brace starts the body.
  for n = 2, #lines do
    if lines[n - 1]:match("{$") then
      count = count + 1
      local outer, inner = lines[n - 1]:match("^ *"), lines[n]:match("^ *")
      H.eq(#inner - #outer, 2, ("%s, line %d"):format(snip.trigger, n))
    end
  end
end
assert(count >= 10, "only " .. count .. " bodies were checked")
H.expand("java", "", "lambda")
H.ls.jump(1)
H.ls.change_choice(1)
H.eq(H.lines(), { "() -> {", "  ", "}" }, "lambda with a block")
LUA
}

# ============================================================================
# HTML
# ============================================================================

test_html_anchor_can_open_in_the_same_tab() {
  run_case <<'LUA'
local H = ...
local new_tab = '<a href="#" target="_blank" rel="noopener">Link text</a>'
H.eq(H.expand("html", "", "a"), { new_tab }, "a")
H.ls.jump(1)
H.ls.change_choice(1)
H.eq(H.lines(), { '<a href="#">Link text</a>' }, "a, choice 2")
H.ls.change_choice(1)
H.eq(H.lines(), { new_tab }, "a, back to choice 1")
H.ls.jump(1)
local node = H.ls.session.current_nodes[vim.api.nvim_get_current_buf()]
H.eq(node:get_text(), { "Link text" }, "the third placeholder")
LUA
}

# ============================================================================
# Markdown
# ============================================================================

test_markdown_frontmatter_has_an_editable_current_date() {
  run_case <<'LUA'
local H = ...
-- A fixed clock: the date must be read when the snippet expands, not when the file loads.
local real_date = os.date
os.date = function(format)
  return real_date(format, os.time({ year = 1999, month = 1, day = 2 }))
end
local lines = H.expand("markdown", "", "frontmatter")
os.date = real_date
H.eq(lines[3], "date: 1999-01-02", "frontmatter")
H.ls.jump(1)
local node = H.ls.session.current_nodes[vim.api.nvim_get_current_buf()]
H.eq(node:get_text(), { "1999-01-02" }, "the second placeholder")
LUA
}

test_markdown_badge_is_a_shields_badge() {
  run_case <<'LUA'
local H = ...
local static = "https://img.shields.io/badge/"
H.eq(
  H.expand("markdown", "", "badge"),
  { "[![label](" .. static .. "label-message-blue)](link)" },
  "badge"
)
-- Typing a label updates the URL, escaped the way shields.io expects.
local node = H.ls.session.current_nodes[vim.api.nvim_get_current_buf()]
node:set_text({ "pre-commit my_hook" })
H.ls.active_update_dependents()
H.eq(
  H.lines(),
  { "[![pre-commit my_hook](" .. static .. "pre--commit_my__hook-message-blue)](link)" },
  "badge with a label"
)
LUA
}

# ============================================================================
# Python: the generated code runs
# ============================================================================

require_python() {
  [[ -n "$PYTHON" ]] && return 0
  skip "python3 is not installed"
  return 1
}

test_python_decorator_keeps_the_function_metadata() {
  require_python || return 0
  run_case <<'LUA'
local H = ...
local lines = H.expand("python", "", "deco")
vim.list_extend(lines, {
  "",
  "@decorator",
  "def greet(name):",
  '    """Say hello."""',
  "    return 'hello ' + name",
  "print(greet.__name__, greet.__doc__, greet('ada'))",
})
local code = table.concat(lines, "\n")
local result = vim.system({ vim.env.PYTHON, "-c", code }, { text = true }):wait()
H.eq({ result.code, result.stdout }, { 0, "greet Say hello. hello ada\n" }, result.stderr)
LUA
}

test_python_csv_mode_matches_the_reader_or_writer() {
  require_python || return 0
  run_case <<'LUA'
local H = ...
vim.cmd.cd(vim.env.HOME)
local function run(lines, extra)
  local code = table.concat(lines, "\n") .. "\n    " .. extra
  local result = vim.system({ vim.env.PYTHON, "-c", code }, { text = true }):wait()
  assert(result.code == 0, result.stderr)
  return result.stdout
end
local reader = H.expand("python", "", "csv")
H.eq(reader[3], "with open('file.csv', 'r', newline='') as f:", "reader")
H.ls.jump(1)
H.ls.change_choice(1)
local writer = H.lines()
H.eq(writer[3], "with open('file.csv', 'w', newline='') as f:", "writer")
run(writer, "writer.writerow({'field1': 'a', 'field2': 'b\\nc'})")
vim.fn.writefile({ "field1,field2", "a,b" }, "file.csv")
H.eq(run(reader, "print([row['field2'] for row in reader])"), "['b']\n", "reader output")
LUA
}

test_python_type_choices_need_no_import() {
  require_python || return 0
  run_case <<'LUA'
local H = ...
H.expand("python", "", "type")
H.ls.jump(1)
local choices = #H.ls.get_current_choices()
assert(choices > 1, "type offers no choices")
local seen, lines = {}, {}
for _ = 1, choices do
  local line = H.lines()[1]
  assert(not seen[line], "repeated choice " .. line)
  seen[line] = true
  table.insert(lines, line)
  H.ls.change_choice(1)
end
assert(seen["var: list[str]"], "no choice for a list with an item type")
local code = table.concat(lines, "\n")
local result = vim.system({ vim.env.PYTHON, "-c", code }, { text = true }):wait()
assert(result.code == 0, result.stderr)
LUA
}

# ============================================================================
# Shell
# ============================================================================

test_shell_for_keeps_arguments_with_spaces_whole() {
  run_case <<'LUA'
local H = ...
local lines = H.expand("sh", "", "for")
H.eq(lines[1], 'for i in "$@"; do', "for")
lines[2] = [[  printf '[%s]' "$i"]]
local file = vim.env.HOME .. "/for.sh"
vim.fn.writefile(lines, file)
local result = vim.system({ "bash", file, "a b", "c" }, { text = true }):wait()
H.eq({ result.code, result.stdout }, { 0, "[a b][c]" }, "output")
LUA
}

test_shell_closing_bracket_follows_the_opening_one() {
  run_case <<'LUA'
local H = ...
for trigger, keyword in pairs({ ["if"] = "then", ["while"] = "do" }) do
  local double, single = "%s [[ condition ]]; %s", "%s [ condition ]; %s"
  H.eq(H.expand("sh", "", trigger)[1], double:format(trigger, keyword), trigger)
  H.eq(H.expand("sh", "", trigger, 2)[1], single:format(trigger, keyword), trigger .. " with [")
  H.ls.change_choice(1)
  H.eq(H.lines()[1], double:format(trigger, keyword), trigger .. " back to [[")
  H.ls.jump(1)
  H.ls.jump(1)
  local node = H.ls.session.current_nodes[vim.api.nvim_get_current_buf()]
  H.eq(node:get_buf_position(), { 1, 2 }, trigger .. ": the third stop is the body")
end
LUA
}

test_shell_redirect_steps_through_every_target() {
  run_case <<'LUA'
local H = ...
H.expand("sh", "", "redirect")
for _, expected in ipairs({ ">> file", "2>&1", "&> file", "< file", "> file" }) do
  H.ls.change_choice(1)
  H.eq(H.lines(), { expected }, "next target")
end
for _, expected in ipairs({ "< file", "&> file", "2>&1" }) do
  H.ls.change_choice(-1)
  H.eq(H.lines(), { expected }, "previous target")
end
LUA
}

test_getopts_expansion_handles_its_option() {
  run_case <<'LUA'
local H = ...
local lines = H.expand("sh", "", "getopts")
H.eq(lines[1], 'while getopts "h" opt; do', "getopts")
local file = vim.env.HOME .. "/getopts.sh"
vim.fn.writefile(lines, file)
local help = vim.system({ "bash", file, "-h" }, { text = true }):wait()
H.eq({ help.code, help.stdout }, { 0, "Usage: " .. file .. " [-h]\n" }, "script -h")
local bad = vim.system({ "bash", file, "-x" }, { text = true }):wait()
H.eq(bad.code, 1, "script -x")
LUA
}

test_read_expansion_works_in_bash_and_zsh() {
  run_case <<'LUA'
local H = ...
local lines = H.expand("sh", "", "read")
table.insert(lines, [[printf '[%s]' "$variable"]])
local file = vim.env.HOME .. "/read.sh"
vim.fn.writefile(lines, file)
for _, shell in ipairs({ "bash", "zsh" }) do
  local result = vim.system({ shell, file }, { text = true, stdin = "a\\b c\n" }):wait()
  H.eq({ result.code, result.stdout }, { 0, "Enter value: [a\\b c]" }, shell)
end
LUA
}

# ============================================================================
# TeX: the backslash of a command may already be typed
# ============================================================================

test_tex_expansion_reuses_a_typed_backslash() {
  run_case <<'LUA'
local H = ...
H.eq(H.expand("tex", "", "eq")[1], "\\begin{equation}", "eq")
H.eq(H.expand("tex", "", "\\eq")[1], "\\begin{equation}", "\\eq")
H.eq(H.expand("tex", "", "\\alpha"), { "\\alpha" }, "\\alpha")
H.eq(H.expand("tex", "", "$x + \\alpha"), { "$x + \\alpha" }, "\\alpha in a line")
H.eq(H.expand("tex", "", "\\sec"), { "\\section{}" }, "\\sec")
LUA
}

test_tex_expansion_keeps_a_line_break_command() {
  run_case <<'LUA'
local H = ...
H.eq(H.expand("tex", "", "a \\\\alpha"), { "a \\\\\\alpha" }, "alpha after a line break")
LUA
}

test_tex_completion_reuses_a_typed_backslash() {
  run_case <<'LUA'
local H = ...
vim.opt.rtp:prepend(H.plugins .. "/blink.cmp")
H.type("tex", "", "\\eq")
H.eq(H.blink_accept("eq", 1)[1], "\\begin{equation}", "\\eq")
H.type("tex", "", "x \\al")
H.eq(H.blink_accept("alpha", 3), { "x \\alpha" }, "partly typed \\al")
H.type("tex", "", "eq")
H.eq(H.blink_accept("eq", 0)[1], "\\begin{equation}", "eq")
LUA
}

# ============================================================================
# Comment tags, available in every filetype
# ============================================================================

test_todo_uses_the_comment_syntax_of_the_buffer() {
  run_case <<'LUA'
local H = ...
for ft, expected in pairs({
  python = "# TODO: ",
  sh = "# TODO: ",
  zsh = "# TODO: ",
  lua = "-- TODO: ",
  cpp = "// TODO: ",
  tex = "% TODO: ",
  html = "<!-- TODO:  -->",
  css = "/* TODO:  */",
}) do
  H.eq(H.expand(ft, "", "todo"), { expected }, ft)
end
H.eq(H.expand("python", "", "    fixme"), { "    # FIXME: " }, "indented fixme")
H.eq(H.expand("lua", "", "hack"), { "-- HACK: " }, "hack")
H.eq(H.expand("lua", "", "todop"), { "-- TODO: [HIGH] " }, "todop")
LUA
}

test_todo_inside_a_comment_adds_no_second_leader() {
  run_case <<'LUA'
local H = ...
H.eq(H.expand("sh", "", "# todo"), { "# TODO: " }, "sh")
H.eq(H.expand("python", "", "x = 1  # todo"), { "x = 1  # TODO: " }, "trailing comment")
H.eq(H.expand("html", "", "<!-- todo"), { "<!-- TODO: " }, "html")
H.eq(H.expand("java", "", " * todo"), { " * TODO: " }, "block comment line")
for _, ft in ipairs({ "c", "cpp", "go", "java", "javascript", "css" }) do
  H.eq(H.expand(ft, "", "/* todo"), { "/* TODO: " }, ft .. ", first line of a block comment")
end
H.eq(H.expand("java", "", "/** todo"), { "/** TODO: " }, "first line of a doc comment")
H.eq(H.expand("java", "", "/* a */ /* todo"), { "/* a */ /* TODO: " }, "second block comment")
-- No space has to precede the marker.
H.eq(H.expand("typescriptreact", "", "<p>{/* todo"), { "<p>{/* TODO: " }, "JSX comment")
H.eq(H.expand("cpp", "", "f(/* todo"), { "f(/* TODO: " }, "comment after a parenthesis")
H.eq(H.expand("css", "", "a{color:red;/* todo"), { "a{color:red;/* TODO: " }, "css, no space")
LUA
}

test_todo_after_a_closed_comment_starts_its_own() {
  run_case <<'LUA'
local H = ...
for _, case in ipairs({
  { "cpp", "x = 1; /* a */ todo", "x = 1; /* a */ // TODO: " },
  { "java", " * a */ todo", " * a */ // TODO: " },
  { "java", " */ todo", " */ // TODO: " },
  { "css", "/* a */ todo", "/* a */ /* TODO:  */" },
  { "html", "<!-- a --> todo", "<!-- a --> <!-- TODO:  -->" },
}) do
  local ft, text, expected = unpack(case)
  H.eq(H.expand(ft, "", text), { expected }, ("%s, %q"):format(ft, text))
end
LUA
}

# "src/*.ts" has the marker of a block comment in it, but starts none.
test_todo_after_a_glob_in_a_string_is_a_comment() {
  run_case <<'LUA'
local H = ...
for _, case in ipairs({
  { "typescript", 'include: ["src/*.ts"], todo', 'include: ["src/*.ts"], // TODO: ' },
  { "javascript", 'glob("lib/**/*.js"); todo', 'glob("lib/**/*.js"); // TODO: ' },
  { "go", 'filepath.Glob("/etc/*") todo', 'filepath.Glob("/etc/*") // TODO: ' },
  { "cpp", 'glob("a/*") /* todo', 'glob("a/*") /* TODO: ' },
  { "java", "/* a/*.b todo", "/* a/*.b TODO: " },
  { "java", " * a/*.b todo", " * a/*.b TODO: " },
}) do
  local ft, text, expected = unpack(case)
  H.eq(H.expand(ft, "", text), { expected }, ("%s, %q"):format(ft, text))
end
LUA
}

test_todo_author_is_the_current_user() {
  USER=ada run_case <<'LUA'
local H = ...
H.eq(H.expand("python", "", "todoa"), { "# TODO(ada): " }, "todoa")
LUA
}

test_todo_stays_out_of_the_menu_in_prose() {
  run_case <<'LUA'
local H = ...
vim.opt.rtp:prepend(H.plugins .. "/blink.cmp")
H.type("python", "", "# todo")
H.eq(H.blink_accept("todo", 2), { "# TODO: " }, "python")
for _, ft in ipairs({ "text", "markdown", "gitcommit", "tex" }) do
  H.type(ft, "", "todo")
  H.eq(H.blink_accept("todo", 0), nil, ft)
end
H.type("text", "", "todo")
H.eq(H.ls.expand(), false, "no comment syntax, so no expansion")
LUA
}

# blink.cmp tells the snippet about the text before the trigger, except when the typed part of the
# trigger is all there is on the line.
test_todo_accepted_after_a_partial_trigger_is_a_comment() {
  run_case <<'LUA'
local H = ...
vim.opt.rtp:prepend(H.plugins .. "/blink.cmp")
for _, case in ipairs({
  { "python", "tod", 0, "todo", "# TODO: " },
  { "c", "hac", 0, "hack", "// HACK: " },
  { "html", "fix", 0, "fixme", "<!-- FIXME:  -->" },
  { "python", "    tod", 4, "todo", "    # TODO: " },
  { "python", "# tod", 2, "todo", "# TODO: " },
  { "html", "<!-- tod", 5, "todo", "<!-- TODO: " },
}) do
  local ft, text, from, label, expected = unpack(case)
  H.type(ft, "", text)
  H.eq(H.blink_accept(label, from), { expected }, ("%s, %q"):format(ft, text))
end
-- A commentstring without markers adds nothing, not even a space.
H.type("python", "", "tod")
vim.bo.commentstring = "%s"
H.eq(H.blink_accept("todo", 0), { "TODO: " }, "no markers")
LUA
}

test_todo_expanded_without_its_trigger_uses_the_comment_syntax() {
  run_case <<'LUA'
local H = ...
local todo
for _, snip in ipairs(H.ls.get_snippets("all")) do
  todo = snip.trigger == "todo" and snip or todo
end
for ft, expected in pairs({ css = "/* TODO:  */", text = "TODO: " }) do
  H.type(ft, "", "")
  H.ls.snip_expand(todo)
  H.eq(H.lines(), { expected }, ft)
end
LUA
}

test_global_triggers_do_not_shadow_a_language() {
  run_case <<'LUA'
local H = ...
local global = {}
for _, snip in ipairs(H.ls.get_snippets("all")) do
  global[snip.trigger] = true
end
assert(next(global), "no snippets are registered for all filetypes")
for file in vim.fs.dir(H.dir) do
  local ft = file:match("^(.+)%.lua$")
  if ft and ft ~= "all" then
    for _, snip in ipairs(H.ls.get_snippets(ft)) do
      assert(not global[snip.trigger], ("%s.lua also defines %q"):format(ft, snip.trigger))
    end
  end
end
LUA
}

# ============================================================================
# README
# ============================================================================

test_readme_lists_real_files_and_triggers() {
  run_case <<'LUA'
local H = ...
local listed = {}
for _, line in ipairs(vim.fn.readfile(H.dir .. "/README.md")) do
  local ft, triggers = line:match("^| `([%w_]+)%.lua`%s*|(.*)|$")
  if ft then
    listed[ft] = true
    local real = {}
    for _, snip in ipairs(H.ls.get_snippets(ft)) do
      real[snip.trigger] = true
    end
    local count = 0
    for trigger in triggers:gmatch("`([^`]+)`") do
      count = count + 1
      assert(real[trigger], ("README lists %q, which %s.lua does not define"):format(trigger, ft))
    end
    assert(count > 0, "README lists no triggers for " .. ft .. ".lua")
  end
  for target in line:gmatch("%]%(([^)#]+)[^)]*%)") do
    if not target:match("^%a+://") then
      assert(vim.uv.fs_stat(H.dir .. "/" .. target), "README links to missing " .. target)
    end
  end
end
for file in vim.fs.dir(H.dir) do
  local ft = file:match("^(.+)%.lua$")
  assert(not ft or listed[ft], "README does not list " .. file)
end
LUA
}

describe "Neovim snippet expansion"
run_test_functions
run_tests
