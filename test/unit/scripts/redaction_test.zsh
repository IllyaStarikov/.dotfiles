#!/usr/bin/env zsh
# What bugreport and censor-env both have to hide, and both have to show.
#
# Each script has its own rules, because a report has to stay readable and goes through them
# twice. A format that is added for one of them is needed in the other as well, so add a
# sample here. What only one of them does is tested in bugreport_test and censor_env_test.

source "${0:A:h:h:h}/lib/test_helpers.zsh"

# bugreport reads files below HOME when it is loaded.
export HOME="$TEST_TMP_DIR/home"
mkdir -p "$HOME"

# The secret in every sample. The samples are put together at run time, so that no line of this
# file looks like a key to a secret scanner. They have fewer than 40 characters without a space,
# because longer words are hidden in any case.
readonly KEY="${(l:12::QW7:)}"

# Print each argument as it appears in a bug report, one line for each.
through_bugreport() {
  (
    source "$DOTFILES_DIR/src/scripts/bugreport"
    local text
    for text in "$@"; do sanitize "$text"; done
  )
}

# Print each argument as censor-env shows it in a variable with a neutral name.
through_censor_env() {
  local -a variables
  local -i i
  for (( i = 1; i <= $#; i++ )); do variables+=("N${(l:3::0:)i}=${argv[i]}"); done
  env -i HOME=/tmp PATH=/usr/bin:/bin "${variables[@]}" "$DOTFILES_DIR/src/scripts/censor-env" \
    | sed -n 's/^N[0-9]*=//p'
}

# Send samples through both scripts and check each line that comes out.
# Usage: check_both <function that gets: output, sample, name of the script> <sample ...>
check_both() {
  local check="$1" script
  shift
  local -a outputs
  local -i i
  for script in bugreport censor_env; do
    outputs=("${(@f)$("through_$script" "$@")}")
    assert_equals "${#outputs}" "$#" "$script should print one line for each sample" || continue
    for (( i = 1; i <= $#; i++ )); do "$check" "${outputs[i]}" "${argv[i]}" "$script"; done
  done
}

is_token_hidden() {
  assert_equals "$1" "a <REDACTED_TOKEN> b" "$3 should hide the token in: $2"
}

test_both_hide_the_tokens_of_vendors() {
  local -a tokens=(
    "sk-ant-ab12"
    "sk-$KEY${KEY[1,4]}"
    "ghp_$KEY${KEY[1,8]}"
    "github_pat_$KEY${KEY[1,8]}"
    "glpat-$KEY${KEY[1,4]}"
    "glrt-$KEY${KEY[1,4]}"
    "gldt-$KEY${KEY[1,4]}"
    "glcbt-64_$KEY${KEY[1,4]}"
    "glptt-$KEY${KEY[1,4]}"
    "npm_$KEY${KEY[1,8]}"
    "hf_$KEY${KEY[1,8]}"
    "gsk_$KEY${KEY[1,8]}"
    "r8_$KEY${KEY[1,8]}"
    "lin_api_$KEY${KEY[1,8]}"
    "AIza$KEY$KEY${KEY[1,6]}"
    "ya29.a0-$KEY${KEY[1,4]}"
    "eyJ$KEY.$KEY.x-_y"
    "AKIA$KEY${KEY[1,4]}"
    "xoxb-12-ab"
    "xoxc-12-ab"
    "xoxd-ab%2Bcd%2Fe-12"
    "xapp-1-A0-12-$KEY"
    "sk_live_ab12"
    "tskey-auth-k1-ab"
    "hvs.$KEY${KEY[1,8]}"
    "hvb.$KEY${KEY[1,8]}"
    "dckr_pat_$KEY${KEY[1,8]}"
  )
  check_both is_token_hidden "a "${^tokens}" b"
}

is_key_hidden() {
  assert_not_contains "$1" "QW7" "$3 should hide the key in: $2"
  assert_contains "$1" "<REDACTED" "$3 should mark what it hides in: $2"
}

test_both_hide_what_a_name_marks_as_secret() {
  check_both is_key_hidden \
    "password=$KEY" \
    "{\"password\":\"$KEY\"}" \
    "{\\\"password\\\":\\\"$KEY\\\"}" \
    "x credentials: $KEY" \
    "x access_key=$KEY" \
    "x encryption_key: $KEY" \
    "run -e OPENAI_KEY=$KEY" \
    "{\"OPENAI_KEY\":\"$KEY\"}" \
    "run -e OPENAI_KEY_2=$KEY" \
    "run -e OPENAI_KEY2=$KEY" \
    "run -e AWS_SESSION=$KEY" \
    "run -e OP_SESSION_my_db=$KEY" \
    "{\"SESSION\":\"$KEY\"}" \
    "x session_id=$KEY" \
    "{\"session_id\":\"$KEY\"}" \
    "{\"sessionId\":\"$KEY\"}" \
    "{\"sessionID\":\"$KEY\"}" \
    "Mcp-Session-Id: $KEY" \
    "run --session-id=$KEY" \
    "https://db/webhook?id=$KEY" \
    "https://db/v1?key=$KEY" \
    "https://db/v1?a=b&key=$KEY" \
    "//db/:_auth=$KEY" \
    "{\"auths\":{\"db\":{\"auth\":\"$KEY\"}}}" \
    "run --proxy-auth=$KEY" \
    "run --oauth=$KEY" \
    "x oauth2: $KEY"
}

test_both_hide_what_follows_a_flag() {
  check_both is_key_hidden \
    "--token $KEY" \
    "x=--api-key $KEY" \
    "run --api-key $KEY --token $KEY -s" \
    "run --db_password $KEY" \
    "run -token $KEY" \
    "run --password 'two $KEY' -s" \
    "run --password \"two $KEY\" -s" \
    "sh -c '--token $KEY'" \
    "[\"--token\",\"$KEY\"]" \
    "{ \"run\", \"--token\", \"$KEY\" }" \
    "curl --cookie sid=$KEY" \
    "curl --cookie a=b; sid=$KEY http://db" \
    "[\"--cookie\",\"sid=$KEY\"]" \
    "run -u bob:$KEY" \
    "x=-u bob:$KEY" \
    "run --user=bob:$KEY"
}

test_both_hide_http_headers() {
  check_both is_key_hidden \
    "Authorization: Basic $KEY" \
    "Authorization: $KEY" \
    "x bearer $KEY" \
    "x BEARER $KEY" \
    "Cookie: sid=$KEY" \
    "Cookie: a=b; sid=$KEY" \
    "set-cookie: sid=$KEY; Path=/" \
    "{\"Cookie\":\"a=b; sid=$KEY\"}" \
    "{\\\"Cookie\\\":\\\"a=b; sid=$KEY\\\"}"
}

is_kept() {
  assert_equals "$1" "$2" "$3 should keep it as it is"
}

test_both_keep_ordinary_text() {
  check_both is_kept \
    "author: x" \
    "auth.log rotated" \
    "a token bucket" \
    "tokenizer loaded" \
    "run --max-tokens 100" \
    "run -u bob --keys 3" \
    "KEY_BACKSPACE=2" \
    "KEY_2=x" \
    "session_start=12" \
    "session: 3" \
    "session_idle=5" \
    "OBSESSION=12" \
    "hotkey: x" \
    "cookies are on" \
    "curl --cookie-jar file" \
    "https://db/hookup?id=1" \
    "xapp-gtk3-module loaded" \
    "r8_unorm"
}

run_test_functions
run_tests
