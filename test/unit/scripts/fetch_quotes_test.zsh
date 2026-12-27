#!/usr/bin/env zsh
# Behavioral tests for fetch-quotes: run it with a stand-in for curl, so that
# nothing here uses the network.

export TEST_DIR="${TEST_DIR:-$(dirname "$0")/../..}"
export DOTFILES_DIR="${DOTFILES_DIR:-$(dirname "$TEST_DIR")}"
source "$TEST_DIR/lib/test_helpers.zsh"

FETCH_QUOTES="$DOTFILES_DIR/src/scripts/fetch-quotes"
WORK="$(mktemp -d "$TEST_TMP_DIR/quotes.XXXXXX")"
CALLS="$WORK/calls"
mkdir -p "$WORK/home" "$WORK/bin"

command -v jq >/dev/null || skip_file "jq is not installed"

# Usage: fetch [argument]...
# Sets OUT, ERR and RC. The private HOME keeps the user's ~/.zshenv from putting
# the real curl before the stand-in.
fetch() {
  rm -f "$CALLS"
  HOME="$WORK/home" ZDOTDIR="$WORK/home" PATH="$WORK/bin:${FETCH_PATH:-$PATH}" \
    "$FETCH_QUOTES" "$@" >"$WORK/out" 2>"$WORK/err" </dev/null
  RC=$?
  OUT="$(<$WORK/out)"
  ERR="$(<$WORK/err)"
}

# Usage: stub <name> <shell code>
stub() {
  print -r -- "#!/bin/sh
$2" >"$WORK/bin/$1"
  chmod +x "$WORK/bin/$1"
}

# Every request is recorded. The answer depends on the API.
use_working_apis() {
  stub curl "echo \"\$*\" >>'$CALLS'
case \"\$*\" in
  *zenquotes*) echo '[{\"q\": \"Stay curious.\", \"a\": \"A. Person\"}]' ;;
  *adviceslip*) echo '{\"slip\": {\"advice\": \"Drink water.\"}}' ;;
esac"
}

use_failing_apis() {
  stub curl "echo \"\$*\" >>'$CALLS'
exit 6"
}

stub sleep "exit 0"

# The lines between the banners
quotes() {
  print -r -- "$OUT" | grep -v -e '═══' -e 'Daily Inspiration' -e '^$'
}

ZEN_QUOTE='💭 "Stay curious."
   — A. Person'
ADVICE='💡 Drink water.'

test_prints_as_many_quotes_as_asked_for() {
  use_working_apis
  fetch 1
  assert_equals "$RC" 0 "$ERR"
  assert_equals "$(quotes)" "$ZEN_QUOTE"

  fetch 2
  assert_equals "$RC" 0 "$ERR"
  assert_equals "$(quotes)" "$ZEN_QUOTE
$ADVICE"
  assert_empty "$ERR"
}

test_prints_five_quotes_by_default() {
  use_working_apis
  fetch
  assert_equals "$(quotes | grep -c -e '💭' -e '💡')" 5
}

test_uses_one_api_when_the_other_fails() {
  stub curl "case \"\$*\" in
  *adviceslip*) echo '{\"slip\": {\"advice\": \"Drink water.\"}}' ;;
  *) exit 6 ;;
esac"
  fetch 2
  assert_equals "$(quotes)" "$ADVICE
$ADVICE"
}

test_gives_up_when_every_request_fails() {
  use_failing_apis
  fetch 5
  assert_failure "$RC"
  assert_empty "$OUT" "There should be no banner without a quote"
  assert_contains "$ERR" "No quotes"
  assert_equals "$(grep -c zenquotes "$CALLS")" 2 "Should try twice, whatever the count"
  assert_equals "$(grep -c adviceslip "$CALLS")" 2 "Should try twice, whatever the count"
}

test_retries_after_one_failed_round() {
  # The first two requests fail, which is one round.
  stub curl "echo \"\$*\" >>'$CALLS'
[ \"\$(grep -c . '$CALLS')\" -gt 2 ] || exit 6
case \"\$*\" in
  *zenquotes*) echo '[{\"q\": \"Stay curious.\", \"a\": \"A. Person\"}]' ;;
esac"
  fetch 1
  assert_equals "$RC" 0 "$ERR"
  assert_equals "$(quotes)" "$ZEN_QUOTE"
}

test_says_when_it_printed_fewer_quotes() {
  # Only the first request succeeds.
  stub curl "echo \"\$*\" >>'$CALLS'
[ \"\$(grep -c . '$CALLS')\" -eq 1 ] || exit 6
echo '[{\"q\": \"Stay curious.\", \"a\": \"A. Person\"}]'"
  fetch 3
  assert_equals "$RC" 0 "$ERR"
  assert_equals "$(quotes)" "$ZEN_QUOTE"
  assert_contains "$ERR" "1 of 3"
}

test_error_replies_are_not_quotes() {
  # ZenQuotes sends its rate limit message in the shape of a quote.
  stub curl "echo \"\$*\" >>'$CALLS'
case \"\$*\" in
  *zenquotes*) echo '[{\"q\": \"Too many requests.\", \"a\": \"zenquotes.io\"}]' ;;
  *adviceslip*) echo '{\"slip\": {\"advice\": \"Drink water.\"}}' ;;
esac"
  fetch 3
  assert_equals "$RC" 0 "$ERR"
  assert_equals "$(quotes)" "$ADVICE
$ADVICE
$ADVICE"
  assert_equals "$(grep -c zenquotes "$CALLS")" 1 "Should not ask again after a rate limit"

  stub curl "case \"\$*\" in
  *zenquotes*) echo '[]' ;;
  *adviceslip*) echo '{\"message\": {\"type\": \"error\", \"text\": \"Not found\"}}' ;;
esac"
  fetch 1
  assert_failure "$RC"
  assert_empty "$OUT"
}

# A terminal obeys escape sequences: OSC 52, for one, sets the clipboard. The
# comparison is in JSON, so that a failure does not send them to the terminal.
test_replies_cannot_control_the_terminal() {
  print -r -- '[{"q": "Stay\u001b]52;c;QUJD\u0007curious.",
    "a": "Zo\u00eb\u009b31m\r\nPer\u007fson"}]' >"$WORK/zenquotes.json"
  print -r -- '{"slip": {"advice": "Drink\twater\u2014\u009d0;title\u009cnow."}}' \
    >"$WORK/adviceslip.json"
  stub curl "case \"\$*\" in
  *zenquotes*) cat '$WORK/zenquotes.json' ;;
  *adviceslip*) cat '$WORK/adviceslip.json' ;;
esac"
  local expected='💭 "Stay ]52;c;QUJD curious."
   — Zoë 31m Per son
💡 Drink water— 0;title now.'
  fetch 2
  assert_equals "$RC" 0 "$ERR"
  assert_equals "$(quotes | jq -Ra .)" "$(print -r -- "$expected" | jq -Ra .)"
}

test_limits_the_time_of_a_request() {
  use_working_apis
  fetch 1
  assert_match "$(<$CALLS)" '--max-time [0-9.]+ '
}

test_help_makes_no_request() {
  local flag
  use_working_apis
  for flag in --help -h; do
    fetch "$flag"
    assert_equals "$RC" 0 "$flag"
    assert_contains "$OUT" "Usage: fetch-quotes" "$flag"
    [[ ! -e "$CALLS" ]] || fail "$flag called curl"
  done
}

test_rejects_a_count_that_is_not_a_positive_integer() {
  local count
  use_working_apis
  for count in abc 0 -1 1.5 5x "a[0]"; do
    fetch "$count"
    assert_equals "$RC" 2 "fetch-quotes '$count'"
    assert_not_empty "$ERR" "fetch-quotes '$count' should explain itself on stderr"
    assert_empty "$OUT" "fetch-quotes '$count'"
    [[ ! -e "$CALLS" ]] || fail "fetch-quotes '$count' called curl"
  done
}

test_names_a_missing_tool() {
  local tools="$WORK/tools" tool
  mkdir -p "$tools"
  ln -sf /usr/bin/* /bin/* "$tools/" 2>/dev/null
  ln -sf "$(whence -p zsh)" "$tools/zsh"
  rm -f "$tools"/{curl,jq} "$WORK/bin/curl"

  local FETCH_PATH="$tools"
  fetch 1
  assert_failure "$RC"
  assert_contains "$OUT$ERR" "curl is required"

  use_working_apis
  fetch 1
  assert_failure "$RC"
  assert_contains "$OUT$ERR" "jq is required"
  assert_contains "$OUT$ERR" "install jq"
}

run_test_functions
rm -rf "$WORK"
run_tests
