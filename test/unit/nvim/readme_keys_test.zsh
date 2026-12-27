#!/usr/bin/env zsh
# Test: the keys in README.md at the top of the repository do what it says. This asks the complete
# configuration, with the installed plugins.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_full.zsh"

# The actions in the table, as patterns for the description of the mapping
typeset -A DESCRIPTIONS=(
  "Find files" "Find Files"
  "Live grep" "Live Grep"
  "File explorer" "Open Explorer"
  "AI chat" "AI Chat"
  "Navigate splits" "Go to * window"
  "Toggle comment" "Comment toggle current line"
)

nvim_full_setup || exit $?
trap nvim_full_cleanup EXIT

cd "$NVIM_FULL_FILES" || exit 1
print 'local x = 1' >example.lua
# One "key<TAB>action" for each row
awk '/^## / { on = ($0 == "## Keybindings") } on && /^[|] `/' "$DOTFILES_DIR/README.md" \
  | sed -nE 's/^\| `([^`]+)` +\| (.*[^ ]) +\|$/\1	\2/p' >rows
# Several keys in one row, such as <C-h/j/k/l>
while IFS=$'\t' read -r cell action; do
  if [[ "$cell" == "<C-"*/*">" ]]; then
    for key in ${(s:/:)${${cell#<C-}%>}}; do print -r -- "<C-$key>"$'\t'"$action"; done
  else
    print -r -- "$cell"$'\t'"$action"
  fi
done <rows >keys

nvim_full_run example.lua <<'LUA'
for line in io.lines("keys") do
  local key = line:match("^[^\t]+")
  child.report(key, child.lua([[
    local map = vim.fn.maparg(..., "n", false, true)
    return map.desc or map.rhs or "not mapped"
  ]], key))
end
LUA

test_keys_do_what_the_table_says() {
  local key action
  local -i count=0
  while IFS=$'\t' read -r key action; do
    count+=1
    if (( ! ${+DESCRIPTIONS[$action]} )); then
      fail "this test does not know the action: $action"
    elif [[ "${fact[$key]:-}" != ${~DESCRIPTIONS[$action]} ]]; then
      fail "$key is ${fact[$key]:-(not reported)}, and not: $action"
    fi
  done <keys
  assert_greater_than $count 5 "the page should list keys"
}

run_test_functions
run_tests
