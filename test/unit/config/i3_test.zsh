#!/usr/bin/env zsh
# Unit tests for src/i3_config. i3 only logs a key that it does not know and then goes on
# without the binding, so the key names are checked here, also where there is no i3.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

I3_CONFIG="$DOTFILES_DIR/src/i3_config"

# Print the bindings of a config, one per line: "<mode> <key> <command>".
bindings() {
  awk '
    $1 == "mode" && $NF == "{" { gsub(/"/, "", $2); mode = $2 }
    $1 == "}" { mode = "" }
    $1 == "bindsym" {
      key = $2
      $1 = $2 = ""
      sub(/^ +/, "")
      print (mode == "" ? "default" : mode), key, $0
    }' "$1"
}

test_every_key_has_a_keysym_name() {
  local mode key command
  local -i count=0
  bindings "$I3_CONFIG" | while read -r mode key command; do
    count+=1
    # "-" and "|" are called minus and bar.
    [[ "${key##*+}" =~ '^[A-Za-z0-9_]+$' ]] || fail "$key is not a key that i3 knows: $command"
  done
  assert_greater_than $count 50 "the bindings should be found"
}

test_no_key_is_bound_twice() {
  assert_empty "$(bindings "$I3_CONFIG" | awk '{ print $1, $2 }' | sort | uniq -d)"
}

test_windows_can_be_split_both_ways() {
  local found="$(bindings "$I3_CONFIG")"
  assert_contains "$found" 'default $mod+minus split h'
  assert_contains "$found" 'default $mod+Shift+backslash split v'
}

# Print what a key does in resize mode.
resizes() {
  bindings "$I3_CONFIG" | awk -v key="$1" '$1 == "resize" && $2 == key { print $4, $5 }'
}

# h, j, k and l are left, down, up and right, as they are for focus and move.
test_resize_mode_uses_the_same_directions_as_focus() {
  local letter arrow
  for letter arrow in h Left j Down k Up l Right; do
    assert_not_empty "$(resizes $arrow)"
    assert_equals "$(resizes $letter)" "$(resizes $arrow)" "$letter should act as $arrow"
  done
}

test_i3_accepts_the_config() {
  if ! command -v i3 >/dev/null 2>&1; then
    skip "i3 is not installed"
    return
  fi
  local output
  output="$(i3 -C -c "$I3_CONFIG" 2>&1)"
  assert_success $? "i3 should accept the config: $output"
  assert_not_contains "$output" "Could not translate"
}

run_test_functions
run_tests
