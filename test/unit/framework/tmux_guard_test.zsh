#!/usr/bin/env zsh
# Self-tests for test/lib/guard/tmux, which keeps tests away from the live tmux server.
#
# No real tmux runs here. The guard is given a recorder as "the real tmux", and the checks
# look at what the recorder was started with.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

describe "tmux guard: tests cannot reach the live server"

setup_test
readonly GUARD_DIR="$TEST_DIR/lib/guard"
readonly WORK="$(mktemp -d "$TEST_TMP_DIR/guard.XXXXXX")"
readonly RECORD="$WORK/record"
readonly LIVE_SOCKET="/tmp/tmux-$UID/default"
STATUS=0
ERRORS=""

# The recorder that stands in for the real tmux. One line for each argument.
mkdir -p "$WORK/bin" "$WORK/sockets" "$WORK/tools"
stand_in "$WORK/bin/tmux" <<<"printf '%s\\n' \"\$@\" >${(q)RECORD}"

# What the guard itself runs, for a PATH without any other tmux.
for tool in basename dirname id mkdir; do
  ln -s "$(whence -p $tool)" "$WORK/tools/$tool"
done

GUARD_PATH="$GUARD_DIR:$WORK/bin:$WORK/tools"

# A guard that takes another guard for the real tmux would never end.
typeset -a LIMIT=()
(( $+commands[gtimeout] )) && LIMIT=(gtimeout 20)
(( $+commands[timeout] )) && LIMIT=(timeout 20)

# Usage: guard [NAME=value...] -- <tmux arguments...>
# Runs the guard with only the given variables. Sets STATUS and ERRORS.
guard() {
  local -a vars=()
  while [[ "$1" != -- ]]; do
    vars+=("$1")
    shift
  done
  shift
  rm -f "$RECORD"
  ERRORS="$("${LIMIT[@]}" env -i PATH="$GUARD_PATH" "${vars[@]}" \
    tmux "$@" 2>&1 >/dev/null)"
  STATUS=$?
}

# The arguments the real tmux was started with, joined by spaces. Empty when it never ran.
recorded() {
  [[ -f "$RECORD" ]] && print -r -- "${(j: :)${(f)"$(<$RECORD)"}}"
}

assert_refused() {
  assert_not_equals "$STATUS" 0 "$1: the guard let it through" || return
  assert_equals "$(recorded)" "" "$1: the real tmux was started" || return
  assert_contains "$ERRORS" "test guard" "$1"
}

test_guard_is_first_in_path() {
  local lib first
  for lib in test_helpers framework; do
    first="$(env -i PATH="$WORK/bin:$PATH" HOME="$WORK" TEST_TMP_DIR="$WORK/tmp" \
      DOTFILES_DIR="$DOTFILES_DIR" zsh -c 'source "$1"; whence -p tmux' - "$TEST_DIR/lib/$lib.zsh")"
    assert_equals "$first" "$GUARD_DIR/tmux" "$lib.zsh puts the guard first"
  done
}

# Tests ask `command -v tmux` whether they have to be skipped.
test_guard_does_not_pretend_that_tmux_is_installed() {
  local found
  found="$(env -i PATH="$WORK/tools" HOME="$WORK" TEST_TMP_DIR="$WORK/tmp" \
    DOTFILES_DIR="$DOTFILES_DIR" "$commands[zsh]" -c \
    'source "$1"; command -v tmux || print none' - "$TEST_DIR/lib/test_helpers.zsh")"
  assert_equals "$found" none
}

test_refuses_when_nothing_names_a_server() {
  guard -- kill-server
  assert_refused "no socket and no TMUX_TMPDIR"
}

# The case that ended the owner's sessions: the directory was removed, tmux fell back to
# /tmp, and kill-server reached the live server.
test_refuses_when_tmux_tmpdir_is_gone() {
  guard TMUX_TMPDIR="$WORK/removed" -- kill-server
  assert_refused "TMUX_TMPDIR that does not exist"
  guard TMUX_TMPDIR="$WORK/removed" -- -L default kill-server
  assert_refused "-L default with a TMUX_TMPDIR that does not exist"
}

test_refuses_the_live_socket() {
  guard TMUX="$LIVE_SOCKET,123,0" -- kill-server
  assert_refused "TMUX of the live server"
  guard -- -S "$LIVE_SOCKET" kill-server
  assert_refused "-S with the live socket"
  guard -- "-S$LIVE_SOCKET" kill-server
  assert_refused "-S joined to the live socket"
  guard TMUX_TMPDIR=/tmp -- kill-server
  assert_refused "TMUX_TMPDIR=/tmp"
  guard TMUX_TMPDIR="$WORK/sockets" -- "-S$LIVE_SOCKET" kill-server
  assert_refused "-S joined to the live socket, with a TMUX_TMPDIR of the test's own"
  guard -- -u -f /dev/null -S "$LIVE_SOCKET" new-session -d
  assert_refused "-S after other options"
  guard TMUX_TMPDIR="$WORK/sockets" -- -f/dev/null -S "$LIVE_SOCKET" kill-server
  assert_refused "-S after an option joined to its value"
  guard -- -S "$WORK/sockets/mine" -S "$LIVE_SOCKET" kill-server
  assert_refused "the last of two -S"
}

# tmux takes `-uS path` and `-uSpath` for `-u -S path`.
test_refuses_the_live_socket_behind_joined_options() {
  guard TMUX_TMPDIR="$WORK/sockets" -- -uS "$LIVE_SOCKET" kill-server
  assert_refused "-uS with the live socket"
  guard TMUX_TMPDIR="$WORK/sockets" -- "-2uS$LIVE_SOCKET" kill-server
  assert_refused "-2uS joined to the live socket"
  guard TMUX_TMPDIR="$WORK/sockets" -- -uf /dev/null -S "$LIVE_SOCKET" kill-server
  assert_refused "-S after joined options that take a value"
}

test_refuses_other_names_of_the_live_socket() {
  ln -s "/tmp/tmux-$UID" "$WORK/link"
  guard -- -S "$WORK/link/default" kill-server
  assert_refused "a linked directory"
  guard -- -L "../tmux-$UID/default" kill-server
  assert_refused "-L with a path to the live socket"
}

# On some systems the live server is not below /tmp. The runner and test_helpers.zsh hand
# its socket to the guard before they hide it from the test.
test_refuses_the_server_the_tests_were_started_in() {
  local live="$WORK/sockets/tmux-$UID/owner"
  mkdir -p "${live:h}"
  : >"$live"
  ln -s "$live" "$WORK/owner_link"
  guard TMUX_GUARD_LIVE="$live" TMUX="$live,1,0" -- kill-server
  assert_refused "TMUX"
  guard TMUX_GUARD_LIVE="$live" -- -S "$live" kill-server
  assert_refused "-S"
  guard TMUX_GUARD_LIVE="$live" -- -S "$WORK/owner_link" kill-server
  assert_refused "-S with a link to the socket"
  guard TMUX_GUARD_LIVE="$live" TMUX_TMPDIR="$WORK/sockets" -- -L owner kill-server
  assert_refused "-L"
  guard TMUX_GUARD_LIVE="$live" TMUX_TMPDIR="$WORK/sockets" -- kill-server
  assert_equals "$(recorded)" "-S $WORK/sockets/tmux-$UID/default kill-server" "another server"
  # Without a running server there is no socket to compare with, only its path.
  rm "$live"
  ln -s "$WORK/sockets" "$WORK/sockets_link"
  guard TMUX_GUARD_LIVE="$live" -- -S "$WORK/sockets_link/tmux-$UID/owner" new-session -d
  assert_refused "-S through a link, before the server runs"
}

test_a_test_file_remembers_the_server_it_was_started_in() {
  local script='source "$1"; print -r -- "$TMUX_GUARD_LIVE"' remembered
  remembered="$(env -i PATH="$PATH" HOME="$WORK" TEST_TMP_DIR="$WORK/tmp" \
    DOTFILES_DIR="$DOTFILES_DIR" TMUX=/run/owner/default,1,0 \
    zsh -c "$script" - "$TEST_DIR/lib/test_helpers.zsh")"
  assert_equals "$remembered" /run/owner/default "from TMUX"
  # A private server that a test starts later is not the live one.
  remembered="$(env -i PATH="$PATH" HOME="$WORK" TEST_TMP_DIR="$WORK/tmp" \
    DOTFILES_DIR="$DOTFILES_DIR" TMUX=/private/socket,1,0 TMUX_GUARD_LIVE=/run/owner/default \
    zsh -c "$script" - "$TEST_DIR/lib/test_helpers.zsh")"
  assert_equals "$remembered" /run/owner/default "from the outer test"
}

# Many tests build a PATH from the few programs that they need. The live socket has the user id
# in its path, so without `id` the guard cannot tell it from others.
test_refuses_every_server_when_the_user_id_is_unknown() {
  local tool GUARD_PATH="$GUARD_DIR:$WORK/bin:$WORK/no_id"
  mkdir "$WORK/no_id"
  for tool in basename dirname mkdir; do
    ln -s "$WORK/tools/$tool" "$WORK/no_id/$tool"
  done
  guard -- -S "$LIVE_SOCKET" kill-server
  assert_refused "-S with the live socket"
  guard TMUX="$LIVE_SOCKET,1,0" -- kill-server
  assert_refused "TMUX of the live server"
  guard TMUX_TMPDIR="$WORK/sockets" -- kill-server
  assert_refused "a server that may be the test's own"
  guard -- -V
  assert_equals "$(recorded)" "-V" "-V needs no server"
}

# "$socket" of a cleanup that runs before the socket was chosen.
test_refuses_an_empty_socket() {
  guard TMUX_TMPDIR="$WORK/sockets" -- -S "" kill-server
  assert_refused "-S with an empty value"
}

test_names_the_socket_of_an_existing_tmux_tmpdir() {
  local named="-S $WORK/sockets/tmux-$UID/default"
  guard TMUX_TMPDIR="$WORK/sockets" -- -f /dev/null new-session -d -s one
  assert_equals "$STATUS" 0 "$ERRORS" || return
  assert_equals "$(recorded)" "$named -f /dev/null new-session -d -s one"
  assert_directory_exists "$WORK/sockets/tmux-$UID"
  # tmux ignores a TMUX without a path.
  guard TMUX=",123,0" TMUX_TMPDIR="$WORK/sockets" -- list-sessions
  assert_equals "$(recorded)" "$named list-sessions" "TMUX without a path"
  # -L asks for a server by name, whatever TMUX says.
  guard TMUX="$WORK/sockets/private,1,0" TMUX_TMPDIR="$WORK/sockets" -- -L default list-sessions
  assert_equals "$(recorded)" "$named -L default list-sessions" "-L default"
}

test_names_the_socket_of_a_private_tmux() {
  guard TMUX="$WORK/sockets/private,123,0" TMUX_TMPDIR="$WORK/removed" -- display-message -p x
  assert_equals "$STATUS" 0 "$ERRORS" || return
  assert_equals "$(recorded)" "-S $WORK/sockets/private display-message -p x"
}

test_passes_a_named_socket_through() {
  guard -- -S "$WORK/sockets/mine" kill-server
  assert_equals "$(recorded)" "-S $WORK/sockets/mine kill-server" "-S" || return
  guard -- "-S$WORK/sockets/mine" kill-server
  assert_equals "$(recorded)" "-S$WORK/sockets/mine kill-server" "-S joined to its value" || return
  guard -- -L "check_$$" -f /dev/null start-server
  assert_equals "$(recorded)" "-L check_$$ -f /dev/null start-server" "-L" || return
  guard -- -V
  assert_equals "$(recorded)" "-V" "-V needs no server" || return
  guard -- -uf /dev/null -uS "$WORK/sockets/mine" kill-server
  assert_equals "$(recorded)" "-uf /dev/null -uS $WORK/sockets/mine kill-server" "joined options"
}

# A command word that looks like an option value must not be taken for one.
test_reads_only_the_options_before_the_command() {
  guard TMUX_TMPDIR="$WORK/removed" -- send-keys -t pane -S "$WORK/sockets/mine"
  assert_refused "an -S that belongs to the command"
}

# A checkout under test brings a guard of its own. Two guards must not start each other.
test_finds_the_real_tmux_behind_other_guards() {
  local other="$WORK/repo/test/lib/guard" GUARD_PATH
  mkdir -p "$other"
  cp "$GUARD_DIR/tmux" "$other/"
  for GUARD_PATH in "$GUARD_DIR:$GUARD_DIR" "$other:$GUARD_DIR" "$GUARD_DIR:$other:$GUARD_DIR"; do
    GUARD_PATH+=":$WORK/bin:$WORK/tools"
    guard -- -V
    assert_equals "$(recorded)" "-V" "$GUARD_PATH: $ERRORS"
  done
}

test_says_when_tmux_is_not_installed() {
  local GUARD_PATH="$GUARD_DIR:$WORK/tools"
  guard -- -V
  assert_equals "$STATUS" 127
  assert_contains "$ERRORS" "not installed"
}

run_test_functions
run_tests
