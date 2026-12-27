#!/usr/bin/env zsh
# Test: doc/assets/README.md lists the files of the demo and has the command that makes demo.pdf,
# and the demo of fixy shows what fixy does.

source "${0:A:h:h:h}/lib/test_helpers.zsh"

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

# Runs the command with programs that only note which TeX engine was started.
test_pdf_command_starts_the_engine_that_made_the_pdf() {
  latexmk -v >/dev/null 2>&1 || { skip "latexmk is not installed"; return; }
  local dir="$TEST_TMP_DIR/pdf" code engine made_by
  code="$(grep -E '^latexmk .*demo\.tex' "$ASSETS/README.md")"
  assert_not_empty "$code" "the page should have the command" || return
  mkdir -p "$dir/home" "$dir/bin"
  ln -s "$DOTFILES_DIR/src/language/latexmkrc" "$dir/home/.latexmkrc"
  cp "$ASSETS/demo.tex" "$dir"
  for engine in lualatex pdflatex xelatex; do
    stand_in "$dir/bin/$engine" <<<"echo $engine >>'$dir/started'; exit 1"
  done
  (cd "$dir" && HOME="$dir/home" PATH="$dir/bin:$PATH" zsh -fc "$code") >"$dir/log" 2>&1

  made_by="$(LC_ALL=C grep -aoE 'Producer \((LuaTeX|pdfTeX)' "$ASSETS/demo.pdf")"
  case "$made_by" in
    *LuaTeX) made_by=lualatex ;;
    *pdfTeX) made_by=pdflatex ;;
    *) fail "demo.pdf does not say what made it" || return ;;
  esac
  assert_file_exists "$dir/started" "$(tail -5 "$dir/log")" || return
  assert_equals "$(sort -u "$dir/started")" "$made_by" "$code"
}

run_test_functions
run_tests
