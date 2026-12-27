#!/usr/bin/env zsh
# Tests of test/lib/press_tab.zsh, which reads what zsh offers after Tab.

source "${0:A:h:h:h}/lib/test_helpers.zsh"
source "$TEST_DIR/lib/press_tab.zsh"

zmodload zsh/zpty 2>/dev/null || skip_file "this zsh has no zsh/zpty module"

export HOME="$TEST_TMP_DIR/home" ZDOTDIR="$TEST_TMP_DIR/home"
mkdir -p "$HOME"

# Write a .zshrc that completes the command `fruit`, saves the process ID of the shell and
# runs some more code.
# Usage: write_zshrc [code]
write_zshrc() {
  rm -f "$HOME/pid"
  cat >"$HOME/.zshrc" <<EOF
print \$\$ >${(q)HOME}/pid
autoload -Uz compinit && compinit -u -D
_fruit() { compadd apple pear }
compdef _fruit fruit
$1
EOF
}

# Check that the shell of the last press_tab has ended.
assert_shell_is_gone() {
  local pid="$(<"$HOME/pid")"
  assert_match "$pid" '^[0-9]+$' "the shell has not read .zshrc" || return
  local -i tries=100
  while kill -0 "$pid" 2>/dev/null && ((tries--)); do sleep 0.05; done
  ! kill -0 "$pid" 2>/dev/null || fail "The shell still runs"
}

test_offers_the_words_and_ends_the_shell() {
  write_zshrc 'source $ZDOTDIR/tab.zsh'
  local -a OFFERED
  press_tab "fruit " || fail "press_tab returned $?"
  assert_not_equals "${OFFERED[(Ie)apple]}" 0 "zsh printed: ${(V)OFFERED}"
  assert_not_equals "${OFFERED[(Ie)pear]}" 0 "zsh printed: ${(V)OFFERED}"
  assert_shell_is_gone
}

# Otherwise the test hangs until the runner stops it, and nothing says why.
test_a_shell_that_waits_for_input_fails_the_test() {
  write_zshrc 'print "Go on?"' # and does not read the startup file
  local output
  local -i limit rc
  # A busy machine can need more than a second to start the shell.
  for limit in 1 20; do
    # In a subshell, whose failed checks do not count here.
    output="$(PRESS_TAB_LIMIT=$limit press_tab "fruit " 2>&1)"
    rc=$?
    [[ "$output" == *"Go on?"* ]] && break
  done
  assert_failure "$rc"
  assert_contains "$output" "has not ended $limit s after its start: fruit <Tab>"
  assert_contains "$output" "It printed: Go on?"
  assert_shell_is_gone
}

run_test_functions
run_tests
