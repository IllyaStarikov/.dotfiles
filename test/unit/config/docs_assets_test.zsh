#!/usr/bin/env zsh
# Test: doc/assets/README.md lists the files of the demo, and the demo of fixy shows what fixy does.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"

readonly ASSETS="$DOTFILES_DIR/doc/assets"

test_every_file_is_listed() {
  [[ -e "$DOTFILES_DIR/.git" ]] || { skip "not a git checkout"; return; }
  local name
  local -a files=()
  # A deleted file is tracked until the commit.
  git -C "$ASSETS" ls-files -- ':!README.md' ':!.gitignore' | while IFS= read -r name; do
    [[ -e "$ASSETS/$name" ]] && files+=("$name")
  done
  assert_greater_than $#files 2 "the directory should have files"
  assert_equals "$(sed -nE 's/^[|] `([^`]+)`.*/\1/p' "$ASSETS/README.md" | sort)" \
    "$(print -rl -- "${(@)files}" | sort)"
}

# Print which quotes a Python program has, or the error when it is not a program.
quotes_in() {
  python3 -c '
import ast, sys
text = open(sys.argv[1], encoding="utf-8").read()
ast.parse(text)
print("smart" if set(text) & set("\u2018\u2019\u201c\u201d") else "plain")
' "$1" 2>&1 | tail -1
}

# Only the quotes are replaced here, so this needs no formatter for Python.
test_fixy_can_replace_the_smart_quotes() {
  command -v python3 >/dev/null || { skip "python3 is not installed"; return; }
  local copy="$TEST_TMP_DIR/sample.py" output
  cp "$ASSETS/sample.py" "$copy"
  assert_equals "$(quotes_in "$copy")" smart "sample.py is for a demo of fixy" || return

  output="$(DOTFILES="$DOTFILES_DIR" zsh -f "$DOTFILES_DIR/src/scripts/fixy" -q "$copy" 2>&1)" \
    || fail "fixy failed: $output"
  assert_equals "$(quotes_in "$copy")" plain "after fixy -q"
}

run_test_functions
run_tests
