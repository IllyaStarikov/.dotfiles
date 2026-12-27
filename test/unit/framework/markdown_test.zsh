#!/usr/bin/env zsh
# Tests of test/lib/markdown.zsh, which reads the pages for the tests of the documentation.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/markdown.zsh"

PAGE="${TEST_TMP_DIR:A}/page.md"
TAB=$'\t'
cat >"$PAGE" <<'PAGE'
# Page

## First

one

```bash
# First
run "$(two -x | \three)"
```

### Below

| Key      | Action  | Command     |
| -------- | ------- | ----------- |
| `a \| b` | Do this | `run \| it` |
| c        |         | -           |

## Second

```lua
local two = 2
```

```bash
last
```
PAGE

# "# First" in the code block is no title.
test_a_section_has_its_subsections_and_ends_at_the_next_one() {
  local text="$(section "$PAGE" First)"
  assert_equals "${${(f)text}[1]}" one
  assert_contains "$text" "### Below"
  assert_contains "$text" "| c "
  assert_not_contains "$text" "## Second"
  assert_equals "$(section "$PAGE" Below | grep -c '^|')" 4
  assert_empty "$(section "$PAGE" Missing)"
}

test_code_comes_from_the_blocks_in_one_language() {
  assert_equals "$(code_in bash <"$PAGE")" $'# First\nrun "$(two -x | \\three)"\nlast'
  assert_equals "$(code_in lua <"$PAGE")" "local two = 2"
  assert_empty "$(code_in sh <"$PAGE")"
}

test_table_rows_are_split_into_cells() {
  assert_equals "$(table_rows <"$PAGE")" \
    "a | b${TAB}Do this${TAB}run | it"$'\n'"c${TAB}${TAB}-"
}

test_commands_are_found_in_every_place() {
  local line='A=1 one "$(two -x | three)" && \four --a="$(five) $(six $(seven) | eight)" # nine'
  assert_equals "$(commands_in "$line" | tr '\n' ' ')" "one two three four five six seven eight "
}

run_test_functions
run_tests
