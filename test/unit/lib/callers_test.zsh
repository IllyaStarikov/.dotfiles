#!/usr/bin/env zsh
# Keeps src/lib free of functions that nothing calls: such code goes stale unnoticed.

# Get the test directory path
TEST_DIR="$(cd "$(dirname "$(dirname "$(dirname "$0")")")" && pwd)"
DOTFILES_DIR="$(dirname "$TEST_DIR")"

# Set up test environment
export TEST_TMP_DIR="${TEST_TMP_DIR:-/tmp/dotfiles_test_$$}"
mkdir -p "$TEST_TMP_DIR"

# Test framework
source "${TEST_DIR}/lib/test_helpers.zsh"

# Kept without a caller: LOG has a wrapper for each level, and warn goes with die.
readonly -a ALLOWED=(TRACE DEBUG INFO ERROR FATAL warn)

# Usage: unused_functions <library dir>
# Print the functions defined there that no script in src/ reaches, directly or through
# another library function. Only a name in command position counts, so a mention in a
# comment or an argument does not hide an unused function.
unused_functions() {
  cat >"$TEST_TMP_DIR/unused.zsh" <<'EOF'
setopt extended_glob
zmodload zsh/parameter
typeset -A body
typeset -a queue

source $LIB/lib.zsh
lib_load_all $LIB/(^(init|lib)).zsh(:t:r)
for name in ${(k)functions_source}; do
  [[ $functions_source[$name] == ${LIB:A}/* ]] && body[$name]=$functions[$name]
done
(( $#body )) || { print "no functions found in $LIB"; exit 1; }

# Usage: enqueue_calls <code>
# Queue the library functions that the code calls.
enqueue_calls() {
  local name line
  # A "(" alone is not enough: messages say "(try --help)".
  local keyword='[[:space:]](if|then|do|else|elif|while|until)'
  local lead='(^[[:space:]]*\(?|[;&|{!`]|[$<>]\(|'$keyword')[[:space:]]*'
  local -a lines=(${${(f)1}:#[[:space:]]#\#*})
  for name in ${(k)body}; do
    # A script that defines the name itself calls its own function.
    [[ -n ${(M)lines:#[[:space:]]#${name}[[:space:]]#\(\)*} ]] && continue
    for line in ${(M)lines:#*${name}*}; do
      [[ $line == [[:space:]]#${name}\)* ]] && continue  # a case label
      [[ $line =~ "${lead}${name}([[:space:];&|)]|\$)" ]] && { queue+=($name); break; }
    done
  done
}

# init.zsh is not a module, but it runs lib_load_core.
enqueue_calls "$(<$LIB/init.zsh)"
for file in $SRC/(scripts|setup|git|theme)/**/*(.); do
  grep -qE 'lib/(init|colors)\.zsh|/common\.sh' $file && enqueue_calls "$(<$file)"
done
while (( $#queue )); do
  name=$queue[1]
  shift queue
  (( ${+body[$name]} )) || continue
  code=$body[$name]
  unset "body[$name]"
  enqueue_calls "$code"
done
print -rl -- ${(ok)body}
EOF
  env -i PATH="$PATH" HOME="$TEST_TMP_DIR" LIB="$1" SRC="$DOTFILES_DIR/src" \
    zsh -f "$TEST_TMP_DIR/unused.zsh" 2>&1
}

test_every_library_function_has_a_caller() {
  local -a unused=(${(f)"$(unused_functions "$DOTFILES_DIR/src/lib")"})
  unused=(${unused:|ALLOWED})
  assert_empty "${unused[*]}" "functions in src/lib that nothing in src/ calls"
}

test_an_unused_function_is_reported() {
  local copy="$TEST_TMP_DIR/callers_lib"
  mkdir -p "$copy"
  cp "$DOTFILES_DIR"/src/lib/*.zsh "$copy/"
  # `join` and `try` are also words in comments, messages and awk code.
  print -r -- 'join() { join_helper "$@"; }
join_helper() { print -r -- "$*"; }
try() { "$@"; }' >>"$copy/utils.zsh"
  local -a unused=(${(f)"$(unused_functions "$copy")"})
  unused=(${unused:|ALLOWED})
  assert_equals "${unused[*]}" "join join_helper try"
}

run_test_functions
run_tests
