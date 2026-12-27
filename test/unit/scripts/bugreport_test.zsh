#!/usr/bin/env zsh
# Test suite for bugreport script
# Tests behavior, not implementation

# Test framework
source "$(dirname "$0")/../../lib/test_helpers.zsh"

# Script under test
SCRIPT_PATH="$DOTFILES_DIR/src/scripts/bugreport"

# The script reads files under HOME and writes next to its own checkout, so it
# gets a private HOME, and tests that build a report run a copy (see run_copy).
SANDBOX="$(mktemp -d "$TEST_TMP_DIR/bugreport.XXXXXX")"
export HOME="$SANDBOX/home"
export XDG_CONFIG_HOME="$HOME/.config" XDG_STATE_HOME="$HOME/.local/state"
export XDG_CACHE_HOME="$HOME/.cache" XDG_DATA_HOME="$HOME/.local/share"
export TMUX_TMPDIR="$SANDBOX"
unset TMUX KITTY_LISTEN_ON NVIM
mkdir -p "$HOME"

COLLECTORS=(
  collect_system_info collect_software_versions collect_dotfiles_config
  collect_nvim_diagnostics collect_shell_diagnostics collect_terminal_info
  collect_theme_info validate_configuration collect_logs collect_debug_info
)

# Prefix for the command that run_copy starts.
RUN_WITH=()

# Made-up credentials are put together at run time, so that no line of this file
# looks like a real one to a secret scanner.
PEM_LABEL="PRIVATE KEY"

# Source a copy of the script in its own checkout and process, with every
# collector stubbed out except the ones named, then run the given code. The
# checkout is $COPY.
# Call a collector as main does: <collector> || log WARN "collector failed". In a
# plain call errexit ends it at the first command that fails, and which one does
# depends on the machine. With the long fpath of Ubuntu, for example, it is the
# list of completions that head cuts off.
# Usage: run_copy <name> <zsh code> [collector ...]
run_copy() {
  COPY="$SANDBOX/$1"
  local code="$2" name
  shift 2
  mkdir -p "$COPY/src/scripts"
  cp "$SCRIPT_PATH" "$COPY/src/scripts/bugreport"
  ln -s "$DOTFILES_DIR/src/lib" "$COPY/src/lib"
  {
    print -r -- "source ${(q)COPY}/src/scripts/bugreport"
    for name in ${COLLECTORS:|argv}; do print -r -- "$name() { : ; }"; done
    print -r -- "$code"
  } > "$COPY/driver.zsh"
  "${RUN_WITH[@]}" zsh "$COPY/driver.zsh"
}

# Unpack the archive that run_copy left behind into $COPY/out.
unpack_report() {
  mkdir -p "$COPY/out"
  tar -xzf "$COPY"/dotfiles_bugreport_*.tar.gz -C "$COPY/out" --strip-components 1
}

# Sanitize each argument on its own and print one line of output for each.
sanitize_each() {
  (
    source "$SCRIPT_PATH"
    local text
    for text in "$@"; do sanitize "$text"; done
  )
}

# True when the UTF-8 locale that the owner's shell exports is installed.
has_utf8_locale() {
  [[ -n "$(locale -a 2>/dev/null | grep -iE '^en_US\.utf-?8$')" ]]
}

# Test that script exists and is executable
test_script_exists() {
  assert_file_exists "$SCRIPT_PATH" "bugreport script should exist"
  assert_executable "$SCRIPT_PATH" "bugreport script should be executable"
}

# Test help output
test_help_output() {
  local output
  output=$("$SCRIPT_PATH" --help 2>&1)
  assert_contains "$output" "Bug Report Generator" "Should show help title"
  assert_contains "$output" "USAGE:" "Should show usage section"
  assert_contains "$output" "OPTIONS:" "Should show options"
  assert_contains "$output" "--test" "Should document test option"
  assert_contains "$output" "--no-logs" "Should document no-logs option"
}

# Test that sanitize function works
test_sanitize_function() {
  # Source the script in a subshell to test the sanitize function
  local result value="${(l:12::Qw7:)}"
  result=$(
    source "$SCRIPT_PATH"
    echo "token=$value" | sanitize
  )
  assert_equals "$result" "token=<REDACTED>" "Should replace the token"
}

# Test invalid option handling
test_invalid_option() {
  local output rc=0
  output=$("$SCRIPT_PATH" --invalid-option 2>&1) || rc=$?
  assert_equals "$rc" 1 "Should fail"
  assert_contains "$output" "Unknown option" "Should report unknown option"
}

test_unknown_test_size_is_rejected() {
  local output size rc
  for size in bogus "" Small; do
    rc=0
    output="$(run_copy "size_${size:-empty}" "main --test=$size" 2>&1)" || rc=$?
    assert_equals "$rc" 1 "Should reject the size '$size'"
    assert_contains "$output" "small, medium or large" "Should name the valid sizes"
    assert_empty "$(print -l "$SANDBOX/size_${size:-empty}"/*bugreport_*(N))" \
      "Should stop before it collects anything"
  done
}

test_test_sizes_select_runner_flags() {
  local size output rc
  local -A flags=(small --quick medium --full large --all)
  for size in "${(@k)flags}"; do
    mkdir -p "$SANDBOX/run_$size/test"
    print -r -- $'#!/bin/sh\necho "$@" > "$(dirname "$0")/args"' \
      > "$SANDBOX/run_$size/test/runner.zsh"
    chmod +x "$SANDBOX/run_$size/test/runner.zsh"
    rc=0
    output="$(run_copy "run_$size" "main --test=$size" 2>&1)" || rc=$?
    assert_success "$rc" "Should accept the size $size: $output" || continue
    assert_equals "$(<"$SANDBOX/run_$size/test/args")" "$flags[$size]"
  done
}

# Test that the script starts when only the system tools are installed
test_missing_commands() {
  local output rc=0
  output=$(PATH=/usr/bin:/bin "$SCRIPT_PATH" --help 2>&1) || rc=$?
  assert_success "$rc" "Should not need optional tools to start"
  assert_contains "$output" "USAGE:" "Should show usage without optional tools"
}

# Credentials in every shape that a config file or a log is likely to hold.
test_sanitize_redacts_credentials() {
  local body="${(l:36::Zx9Kq4:)}" short="${(l:18::Qw7:)}"
  local phrase="two $short"
  local -a inputs=(
    "found github_pat_${body} in env"
    "key sk-proj-${short}-${short}"
    "key sk-${short}"
    "key glpat-${short}"
    "key hf_${body}"
    "key npm_${body}"
    "key AIza${body[1,35]}"
    "--jwt=eyJ${body}.eyJ${short}-_.${short}-${short} --port 1"
    "\"token\": \"${short}\""
    "{\"password\":\"${short}\"}"
    "{\\\"password\\\":\\\"${short}\\\"}"
    "[\"api-key\"] = \"${short}\","
    "export aws_secret_access_key = ${short}"
    "PGPASS=${short}"
    "DB_PASS=${short}"
    "PASSPHRASE=${short}"
    "password = \"${phrase}\""
    "password = '${phrase}'"
    "password=\"cut ${short}"
    "password=a,${short}"
    "postgres://admin:${short}@db/x"
    "redis://:${short}@localhost:6379"
    "postgres://admin:p@${short}@db/x"
    "\"Authorization\": \"Basic ${short}\""
    "Authorization: token ${short}"
    "curl -u admin:${short} http://db"
    "curl --user 'admin:${phrase}' http://db"
    "machine db login admin password ${short}"
    "deploy --token ${short} now"
    "remote_control_password ${short}"
    "-----BEGIN RSA $PEM_LABEL-----\\n${short}\\n-----END RSA $PEM_LABEL-----"
  )
  local -a outputs=("${(@f)$(sanitize_each "${inputs[@]}")}")
  assert_equals "${#outputs}" "${#inputs}" "Should print one line per input" || return

  local i
  for (( i = 1; i <= ${#inputs}; i++ )); do
    assert_not_contains "${outputs[i]}" "Qw7Qw7" "Should redact: ${inputs[i]}"
    assert_not_contains "${outputs[i]}" "Zx9Kq4" "Should redact: ${inputs[i]}"
    assert_contains "${outputs[i]}" "<REDACTED" "Should mark the redaction: ${inputs[i]}"
  done
}

# Diagnostics that only resemble a secret have to stay readable.
test_sanitize_keeps_diagnostics() {
  local -a inputs=(
    "Tests passed: 86"
    "tokenizer loaded"
    "PATH=/bin"
    "time 12:34:56 at foo::bar"
    "disk-utility-background-worker started"
    "git push -u origin main"
    '{"name":"lua_ls","version":3}'
    "primary_key: id"
    "basic setup done"
    "missing credentials file"
  )
  local -a outputs=("${(@f)$(sanitize_each "${inputs[@]}")}")
  local i
  for (( i = 1; i <= ${#inputs}; i++ )); do
    assert_equals "${outputs[i]}" "${inputs[i]}" "Should keep it as it is"
  done
}

# Text after a redacted value on the same line is still useful.
test_sanitize_keeps_text_around_value() {
  local -a outputs=("${(@f)$(sanitize_each \
    '{"token": "abc", "name": "lua_ls"}' 'password = "two words" # note')}")
  assert_equals "${outputs[1]}" '{"token": <REDACTED>, "name": "lua_ls"}'
  assert_equals "${outputs[2]}" 'password = <REDACTED> # note'
}

# Collectors sanitize their output and the final sweep does it again.
test_sanitize_twice_changes_nothing_more() {
  local text=$'{"token":"abc","name":"lua_ls"}\ncurl -u me:pw http://a:b@db/x end\n'
  text+=$'password = "two words" # note\ndeploy --token abc now\nlogin me password pw end\n'
  text+=$'see "https://hooks.slack.com/services/T1/B2/ab" end\n'
  text+=$'run --cookie a=b; c=abc http://db/x end\nAWS_SESSION=abc session_id=abc end\n'
  text+=$'Cookie: a=b; c=d\n{"Cookie":"a=b; c=d","id":1}\n'
  text+=$'{\\"Cookie\\":\\"a=b; c=d\\",\\"id\\":1}\n'
  text+=$'X_KEY=abc end\n["X_KEY"] = "a b", id = 1\n_auth=abc end\nget http://db/x?key=abc end\n'
  text+=$'{ "--token", "abc", "--port" }\nOPTS=--api-key abc -u me:pw end\na bearer abc end\n'
  text+=$'user.name=Two Words'
  local once twice
  once="$(source "$SCRIPT_PATH"; print -r -- "$text" | sanitize)"
  twice="$(source "$SCRIPT_PATH"; print -r -- "$once" | sanitize)"
  assert_not_contains "$once" "abc"
  assert_contains "$once" '"name":"lua_ls"'
  assert_equals "$twice" "$once"
}

# A key spans lines, and a report file goes through the sanitizer twice.
test_sanitize_redacts_private_key_block() {
  local block=$'before\n-----BEGIN OPENSSH '"$PEM_LABEL"$'-----\nb3Blbn\n\nAAAAsecret=\n'
  block+="-----END OPENSSH $PEM_LABEL-----"$'\nafter'
  local result
  result="$(source "$SCRIPT_PATH"; print -r -- "$block" | sanitize | sanitize)"
  assert_not_contains "$result" "b3Blbn"
  assert_not_contains "$result" "AAAAsecret"
  assert_contains "$result" "before"
  assert_contains "$result" "after" "Should resume after the key"

  # Text of the key can share a line with the marker
  block="-----BEGIN RSA $PEM_LABEL----- MIIfirst"$'\nMIIsecond\n'
  block+="MIIthird -----END RSA $PEM_LABEL-----"
  assert_not_contains "$(sanitize_each "$block")" "MII"
}

test_sanitize_redacts_machine_identifiers() {
  local -a inputs=(
    "Serial Number (system): ABCD123XYZ"
    "Hardware UUID: ABCD123XYZ-1234"
    "inet6 fe80::1c2b:3aff:fe4d:5e6f%en0 prefixlen 64"
    "inet6 2601:abc:1:2::5 prefixlen 64"
    "route 2601:abc:1:2::/64 en0"
    "inet6 2601:abc:1:2:3:4:5:6 prefixlen 64"
    "ether a4:83:e7:12:34:56"
  )
  local -a outputs=("${(@f)$(sanitize_each "${inputs[@]}")}")
  assert_equals "${#outputs}" "${#inputs}" "Should print one line per input" || return
  local i
  for (( i = 1; i <= ${#inputs}; i++ )); do
    assert_not_contains "${outputs[i]}" "ABCD123XYZ"
    assert_not_contains "${outputs[i]}" "3aff"
    assert_not_contains "${outputs[i]}" "abc:1"
    assert_not_contains "${outputs[i]}" "a4:83"
  done
  assert_contains "${outputs[7]}" "<MAC_ADDRESS>" "Should not call a MAC address IPv6"
}

# Known shapes, and what becomes of them and of the text around them. The tokens of
# vendors are in redaction_test.zsh, which sends them through censor-env as well.
test_sanitize_replaces_known_shapes() {
  local body="${(l:36::Zx9Kq4:)}" input result
  local -a inputs results
  for input result in \
    "a $body$body b" "a <REDACTED_TOKEN> b" \
    "a Bearer ab12 b" "a Bearer <REDACTED> b" \
    "a bearer ab12 b" "a bearer <REDACTED> b" \
    "> cookie: a=b; c=ab12" "> cookie: <REDACTED>" \
    '{"Set-Cookie":"a=b; c=ab12","id":1}' '{"Set-Cookie":<REDACTED>,"id":1}' \
    '["X_KEY"] = "ab12", id = 1' '["X_KEY"] = <REDACTED>, id = 1' \
    '{ "--token", "ab12", "--port" }' '{ "--token", <REDACTED>, "--port" }' \
    "a --cookie a=b; c=ab12 http://db/x b" "a --cookie <REDACTED> http://db/x b" \
    "a OP_SESSION_x=ab12 b" "a OP_SESSION_x=<REDACTED> b" \
    "a ssh://bob:ab12@db/x b" "a ssh://<REDACTED>@db/x b" \
    "a https://hooks.slack.com/services/T1/B2/ab12 b" "a https://<REDACTED> b" \
    '{"url":"https://db/webhooks/1/ab12","id":1}' '{"url":"https://<REDACTED>","id":1}' \
    "a 203.0.113.9 b" "a <IP_ADDRESS> b" \
    "a bob@example.org b" "a <EMAIL> b" \
    "a git@example.org:bob/x.git b" "a <EMAIL>:<GITHUB_USER>/x.git b" \
    "a MACHINE_TYPE=ab12 b" "a MACHINE_TYPE=<REDACTED> b"; do
    inputs+=("$input") results+=("$result")
  done
  local -a outputs=("${(@f)$(sanitize_each "${inputs[@]}")}")
  assert_equals "${#outputs}" "${#inputs}" "Should print one line per input" || return
  local -i i
  for (( i = 1; i <= ${#inputs}; i++ )); do
    assert_equals "${outputs[i]}" "${results[i]}" "Should replace: ${inputs[i]}"
  done
}

# The names in the other rules are not repeated here: make a sample from the
# pattern of each one. A rule that is gone leaves no sample, so their number counts
# too. Change it when you add or remove a rule.
test_sanitize_redacts_internal_names() {
  setopt local_options extended_glob
  # Each rule reads -e 's/<pattern>/<result>/g', and a slash inside is escaped
  local escaped='\/' slash=$'\1' rule pattern result word
  local shapes='<(REDACTED_TOKEN|IP_ADDRESS|IPV6_ADDRESS|EMAIL|GITHUB_USER)>'
  local -i rules=0
  local -a samples results
  for rule in "${(@f)$(sed -nE "s/^ +-e 's\/(.*)\/g' .*/\1/p" "$SCRIPT_PATH")}"; do
    rule="${rule//"$escaped"/$slash}"
    pattern="${rule%%/*}" result="${${rule#*/}//$slash//}"
    [[ "$result" == *\\* || "$result" =~ "$shapes" ]] && continue
    rules+=1
    pattern="${${pattern//$slash//}//\\./.}"
    # A hyphen matches every set of characters in these rules
    pattern="${${pattern//\[:space:\]/ }//\[[^]]##\][*+]#/-}"
    for word in "${(@s:|:)${pattern//[()]/}}"; do samples+=("$word") results+=("$result"); done
  done
  assert_equals "$rules" 23 "Should find the rules in the script" || return

  local -a outputs=("${(@f)$(sanitize_each "${samples[@]}" "${(@)samples/(#m)*/$MATCH $MATCH}")}")
  local -i i
  for (( i = 1; i <= ${#samples}; i++ )); do
    assert_equals "${outputs[i]}" "${results[i]}"
    assert_not_contains "${outputs[i + ${#samples}]}" "${samples[i]}" "Should redact both"
  done
}

test_sanitize_redacts_user_name() {
  local me="$(whoami)"
  local result="$(sanitize_each "-rw-r--r-- $me $me staff ${me}_x")"
  assert_not_contains "$result" "$me"
}

# Sanitize text on a machine with the given name, with one line of output for each. A Mac has two
# more names, which scutil gives. Without them, scutil fails as it does where it is missing.
# Usage: [LOCAL_HOST_NAME=<name>] [COMPUTER_NAME=<name>] sanitize_on_host <host name> <text ...>
sanitize_on_host() {
  (
    host="$1"
    shift
    uname() { if [[ "$1" == -n ]]; then print -r -- "$host"; else command uname "$@"; fi; }
    scutil() {
      local -A names=(LocalHostName "${LOCAL_HOST_NAME-}" ComputerName "${COMPUTER_NAME-}")
      [[ "$1" == --get && -n "${names[$2]-}" ]] && print -r -- "${names[$2]}"
    }
    sanitize_each "$@"
  )
}

test_sanitize_redacts_host_name() {
  local me="$(whoami)"
  local -a outputs=("${(@f)$(sanitize_on_host workbox7.example.org \
    "Dec 27 10:00:01 workbox7 CRON[1]: x" "HOSTNAME=workbox7.example.org" \
    "root@workbox7:/var" "http://workbox7.local:8080/x" ".zcompdump-workbox7-5.9" \
    "workbox7 workbox7,workbox7.example.org" "workbox70 myworkbox7")}")
  assert_equals "${outputs[1]}" "Dec 27 10:00:01 <HOSTNAME> CRON[1]: x"
  assert_equals "${outputs[2]}" "HOSTNAME=<HOSTNAME>" "Should hide the domain as well"
  assert_equals "${outputs[3]}" "root@<HOSTNAME>:/var"
  assert_equals "${outputs[4]}" "http://<HOSTNAME>:8080/x"
  assert_equals "${outputs[5]}" ".zcompdump-<HOSTNAME>-5.9"
  assert_equals "${outputs[6]}" "<HOSTNAME> <HOSTNAME>,<HOSTNAME>"
  assert_equals "${outputs[7]}" "workbox70 myworkbox7" "Should look for the whole name"

  assert_equals "$(sanitize_on_host "$me-mac" "a $me-mac b")" "a <HOSTNAME> b" \
    "Should hide a name that has the user name in it"
}

# The log of a Mac uses these names, and a network can give the machine another uname -n.
test_sanitize_redacts_the_other_names_of_a_mac() {
  local -a outputs=("${(@f)$(LOCAL_HOST_NAME=Janes-generic COMPUTER_NAME="Jane’s Desk (7)" \
    sanitize_on_host generic.example.org \
    "re-adding Janes-generic._companion-link._tcp.local." "name: 'Jane’s Desk (7)'" \
    "generic: up" "Janes-generic2 Desk")}")
  assert_equals "${outputs[1]}" "re-adding <HOSTNAME>_companion-link._tcp.local." \
    "Should hide the longer name first, and all of it"
  assert_equals "${outputs[2]}" "name: '<HOSTNAME>'"
  assert_equals "${outputs[3]}" "<HOSTNAME>: up"
  assert_equals "${outputs[4]}" "Janes-generic2 Desk" "Should look for the whole name"

  assert_equals "$(LOCAL_HOST_NAME=workbox7 COMPUTER_NAME=localhost \
    sanitize_on_host workbox7 "workbox7 localhost")" "<HOSTNAME> localhost" \
    "Should take a name once, and leave localhost"
}

# A machine often has the name of its distribution, which the report has to show.
test_sanitize_keeps_what_only_resembles_the_host_name() {
  assert_equals "$(sanitize_on_host ubuntu "ubuntu: Ubuntu 24.04.3 LTS")" \
    "<HOSTNAME>: Ubuntu 24.04.3 LTS"
  assert_equals "$(sanitize_on_host localhost "http://localhost:80")" "http://localhost:80"
  assert_equals "$(sanitize_on_host "" "a = b")" "a = b" "Should do without a host name"
}

# zsh's echo would expand these, and \c would cut off the rest of the text.
test_sanitize_keeps_backslashes() {
  local text=$'one\nalias x=\\ctail\nC:\\new\\table'
  assert_equals "$(sanitize_each "$text")" "$text"
  assert_equals "$(source "$SCRIPT_PATH"; print -r -- "$text" | sanitize)" "$text"
  assert_equals "$(source "$SCRIPT_PATH"; SANITIZE_OUTPUT=0; sanitize "$text")" "$text"
}

# BSD sed rejects a byte that is not valid in the current locale.
# The text is given in bytes, because zsh cannot expand \u00e9 in the C locale.
test_sanitize_accepts_invalid_utf8() {
  has_utf8_locale || { skip "The en_US.UTF-8 locale is not installed"; return; }
  local result rc=0
  result="$(
    export LC_ALL=en_US.UTF-8
    source "$SCRIPT_PATH"
    print -r -- $'caf\xc3\xa9 password=hunter2 \xff end' | sanitize
  )" || rc=$?
  assert_success "$rc"
  assert_not_contains "$result" "hunter2"
  assert_contains "$result" $'caf\xc3\xa9' "Should keep valid UTF-8 text"
  assert_contains "$result" "end"
}

test_archive_is_sanitized() {
  has_utf8_locale || { skip "The en_US.UTF-8 locale is not installed"; return; }
  local rc=0
  LC_ALL=en_US.UTF-8 run_copy archive '
    collect_system_info() {
      print -r -- $'\''password=hunter2\nbad \xff byte\n/Users/bob/x'\'' \
        > "$REPORT_DIR/config/raw.txt"
      print -r -- "password=hunter2" > "$REPORT_DIR/logs/no_extension"
    }
    main' > "$SANDBOX/archive.log" 2>&1 || rc=$?
  assert_success "$rc" || return
  unpack_report
  assert_file_exists "$COPY/out/config/raw.txt"
  assert_contains "$(<"$COPY/out/config/raw.txt")" "/Users/<USER>/x"
  assert_empty "$(grep -rlaE 'hunter2|bob' "$COPY/out")" "Should leave no secret in the archive"
  assert_empty "$(print -l "$COPY"/out/**/*.(sanitized|scrubbed)(N))" "Should leave no temp file"
  # tar records the names of the owner and the group of each file unless it is told not to.
  assert_empty "$(tar -tvzf "$COPY"/dotfiles_bugreport_*.tar.gz | grep -E "(^| )$(id -un)[ /]")" \
    "Should not name the user in the headers of the archive"
}

test_archive_omits_file_when_sanitizer_fails() {
  local rc=0
  run_copy failing '
    collect_system_info() { print -r -- "password=hunter2" > "$REPORT_DIR/config/raw.txt"; }
    collect_debug_info() { sed() { print -r -- "partial"; return 1; }; }
    main' > "$SANDBOX/failing.log" 2>&1 || rc=$?
  assert_success "$rc" || return
  unpack_report
  assert_equals "$(<"$COPY/out/config/raw.txt")" "<omitted: sanitizer failed>"
  assert_empty "$(print -l "$COPY"/out/**/*.sanitized(N))" "Should leave no temp file"
  assert_contains "$(<"$SANDBOX/failing.log")" "raw.txt" "Should name the omitted file"
  assert_contains "${"$(<"$SANDBOX/failing.log")"##*complete!}" "config/raw.txt" \
    "Should name it in the closing message"
}

test_environment_report_hides_secrets() {
  local value="${(l:12::Qw7:)}"
  # Only made-up variables: a failure prints part of the report.
  local -a RUN_WITH=(
    env -i HOME="$HOME" PATH="$PATH" TERM=dumb SHELL=/bin/sh DOTFILES="$DOTFILES_DIR"
    PGPASS="$value" DATABASE_URL="db-$value" SENTRY_DSN="$value" GH_PAT="$value"
    SSH_PRIVATE_KEY=$'-----BEGIN\n'"$value" NEUTRAL_NAME=$'first\nsecond'
    AWS_SESSION="$value" OP_SESSION_me="$value" SLACK_WEBHOOK="$value" WEBHOOK_URL="$value"
    ALERT_URL="https://discord.com/api/webhooks/1/$value" NEUTRAL_VALUE=x_session_y
  )
  run_copy environment '
      mkdir -p "$REPORT_DIR/system"
      collect_system_info || log WARN "collector failed"
      cp "$REPORT_DIR/system/"*.txt "$REPORT_DIR/../"' \
    collect_system_info > "$SANDBOX/environment.log" 2>&1
  local report="$(<"$COPY/environment.txt")"
  assert_not_contains "$report" "Qw7"
  assert_contains "$report" "PATH=" "Should keep PATH"
  assert_contains "$report" 'NEUTRAL_NAME=first\nsecond' "Should keep a value on one line"
  assert_contains "$report" "NEUTRAL_VALUE=x_session_y" "Should look for this word in the name"
  assert_contains "$report" $'\nALERT_URL=https://<REDACTED>\n'
  # What the script sets for the programs that it starts is no setting of the user
  local -a own=("${(@M)${(@f)report}:#(RUSTUP|GIT_|CI=|DOTFILES_SKIP)*}")
  assert_empty "${(F)own}" "Should not list its own settings"
  assert_not_contains "$(<"$COPY/system_info.txt")" "Serial"
}

# The library exports its color codes. One of them in the report would color
# everything that a terminal prints after it.
test_environment_report_has_no_escape_characters() {
  local -a RUN_WITH=(
    env -i HOME="$HOME" PATH="$PATH" TERM=dumb SHELL=/bin/sh
    LESS_TERMCAP_md=$'\e[1;31m' MULTI_LINE=$'first\n\e[1mbold' NEUTRAL_NAME=kept
  )
  run_copy escapes '
      system_profiler() { echo "Model Name: x"; }
      mkdir -p "$REPORT_DIR/system"
      collect_system_info || log WARN "collector failed"
      cp "$REPORT_DIR/system/environment.txt" "$REPORT_DIR/../"' \
    collect_system_info > "$SANDBOX/escapes.log" 2>&1
  local report="$(<"$COPY/environment.txt")"
  assert_not_contains "$report" $'\e'
  assert_contains "$report" "NEUTRAL_NAME=kept"
}

# errexit has to end the script there, before it collects anything.
test_stops_when_the_library_does_not_load() {
  local output rc=0
  output="$(DOTFILES="$SANDBOX/nowhere" "$SCRIPT_PATH" --help 2>&1)" || rc=$?
  assert_equals "$rc" 1
  assert_contains "$output" "DOTFILES directory not found"
  assert_not_contains "$output" "USAGE:"
}

# symlinks.sh links the script into ~/.local/bin.
test_runs_through_symlink() {
  local output rc=0
  ln -s "$SCRIPT_PATH" "$SANDBOX/linked"
  output="$(env -u DOTFILES "$SANDBOX/linked" --help 2>&1)" || rc=$?
  assert_success "$rc" "Should start through a symlink: $output"
  assert_contains "$output" "Bug Report Generator"
}

# Usage: check_interrupt <signal> <expected status>
check_interrupt() {
  local started="$SANDBOX/started_$1" rc=0 pid
  # A background job shares our process group and ignores SIGINT; undo both.
  local -a RUN_WITH=(perl -e 'setpgrp; $SIG{INT} = "DEFAULT"; exec @ARGV or die')
  run_copy "signal_$1" "
    collect_system_info() { print \$\$ > ${(q)started}; sleep 20; }
    collect_debug_info() { : > ${(q)started}.later; }
    main" > "$SANDBOX/signal_$1.log" 2>&1 &
  pid=$!
  local copy="$SANDBOX/signal_$1"
  local -i tries=0
  until [[ -s "$started" ]] || (( ++tries > 200 )); do sleep 0.05; done
  assert_file_exists "$started" || return
  kill "-$1" -- "-$(<"$started")"
  wait "$pid" || rc=$?

  assert_equals "$rc" "$2" "Should exit with the status for SIG$1"
  [[ ! -e "$started.later" ]] || fail "Should not run the remaining collectors"
  assert_empty "$(print -l "$copy"/bugreport_*(N))" "Should remove the partial report"
}

test_interrupt_stops_the_run() {
  (( $+commands[perl] )) || { skip "perl is not installed"; return; }
  check_interrupt INT 130
  check_interrupt TERM 143
}

test_checkhealth_is_complete() {
  (( $+commands[nvim] )) || { skip "nvim is not installed"; return; }
  local RUN_HOME
  local -a RUN_WITH
  # With git and curl it would ask GitHub and PyPI for the latest versions
  private_home health
  only_fake_commands health
  real_command health nvim
  run_copy health '
    setup_report_dir
    collect_checkhealth
    cp "$REPORT_DIR/config/nvim_checkhealth.txt" "$REPORT_DIR/../"' \
    > "$SANDBOX/health.log" 2>&1
  local report="$(<"$COPY/nvim_checkhealth.txt")"
  assert_contains "$report" "vim.health" "Should have the first section"
  assert_contains "$report" "vim.treesitter" "Should have a late section"
}

# Print the validation report for a given checkhealth file.
# Usage: validation_report <name> <code that writes $health>
validation_report() {
  run_copy "$1" "
    setup_report_dir
    health=\"\$REPORT_DIR/config/nvim_checkhealth.txt\"
    $2
    validate_configuration || log WARN 'collector failed'
    cp \"\$REPORT_DIR/config/validation_report.txt\" \"\$REPORT_DIR/../\"" \
    validate_configuration > "$SANDBOX/$1.log" 2>&1
  print -r -- "$(<"$SANDBOX/$1/validation_report.txt")"
}

test_validation_reports_missing_checkhealth() {
  local report
  report="$(validation_report health_empty ': > "$health"')"
  assert_not_contains "$report" "No issues found"
  assert_contains "$report" "Checkhealth not available"

  report="$(validation_report health_failed 'nvim() { return 1; }
    timeout() { return 1; }; gtimeout() { return 1; }
    collect_checkhealth')"
  assert_contains "$report" "Checkhealth not available"

  report="$(validation_report health_clean 'print -r -- "OK all good" > "$health"')"
  assert_contains "$report" "No issues found in checkhealth"

  report="$(validation_report health_bad 'print -r -- "- ERROR broken" > "$health"')"
  assert_contains "$report" "- ERROR broken"
}

# Start run_copy with its own HOME, and with fake commands first in PATH.
# Usage: private_home <name> [fake command ...]   (sets RUN_HOME and RUN_WITH)
private_home() {
  RUN_HOME="$SANDBOX/$1_home"
  local bin="$SANDBOX/$1_bin" name
  shift
  mkdir -p "$RUN_HOME" "$bin"
  for name in "$@"; do stand_in "$bin/$name" <<<'exit 0'; done
  RUN_WITH=(
    env -u ZDOTDIR -u ZINIT_HOME HOME="$RUN_HOME" PATH="$bin:$PATH"
    XDG_CONFIG_HOME="$RUN_HOME/.config" XDG_STATE_HOME="$RUN_HOME/.local/state"
    XDG_CACHE_HOME="$RUN_HOME/.cache" XDG_DATA_HOME="$RUN_HOME/.local/share"
  )
}

# Put a fake command first in PATH for the private_home named.
# Usage: fake_command <name> <command> <shell code>
fake_command() {
  stand_in "$SANDBOX/$1_bin/$2" <<<"$3"
}

# Put a command of this machine there, where only_fake_commands hides the rest.
# Usage: real_command <name> <command>
real_command() {
  fake_command "$1" "$2" "exec ${(q)commands[$2]} \"\$@\""
}

# Leave nothing in PATH for the private_home named but its fake commands, a
# timeout without a clock, and the basic tools that the script itself needs.
only_fake_commands() {
  local tool
  fake_command "$1" timeout 'while [ "${1#--}" != "$1" ]; do shift; done; shift; exec "$@"'
  fake_command "$1" tmux 'exit 0'
  for tool in awk basename cat cp cut date dirname env find grep head id ls mkdir mv rm sed sh \
    sort tail tr uname wc whoami yes zsh; do
    [[ -e "$SANDBOX/$1_bin/$tool" ]] || ln -s "${commands[$tool]:A}" "$SANDBOX/$1_bin/$tool"
  done
  RUN_WITH+=(PATH="$SANDBOX/$1_bin")
}

# Record each start of sed below the private_home named: the sanitizer is one sed.
# Usage: count_sed <name>, and after the run: sed_calls <name>
count_sed() {
  fake_command "$1" sed "echo x >> ${(qq)SANDBOX}/$1_sed"$'\nexec '"$commands[sed]"' "$@"'
}

sed_calls() {
  grep -c x "$SANDBOX/$1_sed"
}

# True when the script can put a time limit on a command.
has_timeout() {
  (( $+commands[timeout] || $+commands[gtimeout] ))
}

# Sanitizing an empty argument must not wait for, or use up, the input.
test_sanitize_empty_argument_leaves_input_alone() {
  local result
  result="$(source "$SCRIPT_PATH"; print -r -- "next" | { sanitize ""; cat; })"
  assert_equals "$result" $'\nnext'
}

test_startup_log_without_errors() {
  local RUN_HOME log
  local -a RUN_WITH
  private_home startup_log nvim
  log="$RUN_HOME/.local/state/nvim/startup_errors.log"
  mkdir -p "${log:h}"

  local code='setup_report_dir
    collect_nvim_diagnostics || log WARN "collector failed"
    cp "$REPORT_DIR/config/nvim_critical_checks.txt" "$REPORT_DIR/../"' rc=0
  print -r -- "INFO: all good" > "$log"
  run_copy startup_clean "$code" collect_nvim_diagnostics \
    > "$SANDBOX/startup_clean.log" 2>&1 || rc=$?
  assert_success "$rc" "Should survive a log without errors"
  assert_file_exists "$COPY/nvim_critical_checks.txt" || return
  local report="$(<"$COPY/nvim_critical_checks.txt")"
  assert_contains "$report" "No Neovim startup errors"
  assert_contains "$report" "Common Issues Check" "Should finish the report"
  assert_match "$report" $'Swap files:\n *0\nShada file size:\nNo shada file\nLazy' \
    "Should say once that these are missing"

  mkdir -p "${log:h}/swap" "${log:h}/shada"
  : > "${log:h}/swap/a.swp"
  print -r -- "history" > "${log:h}/shada/main.shada"
  print -r -- $'Error: password=hunter2\n\nError: second' >> "$log"
  run_copy startup_bad "$code" collect_nvim_diagnostics > "$SANDBOX/startup_bad.log" 2>&1
  report="$(<"$COPY/nvim_critical_checks.txt")"
  assert_contains "$report" "Found 2 Neovim startup errors"
  assert_contains "$report" "Error: second"
  assert_not_contains "$report" "hunter2"
  assert_match "$report" $'Swap files:\n *1\n'
  assert_match "$report" $'Shada file size:\n[^\n]+/shada/main.shada\n'
}

# Neovim writes the profile to a file: nothing of it belongs on the terminal.
test_startup_profile_stays_off_the_terminal() {
  local RUN_HOME output profile
  local -a RUN_WITH
  private_home profile
  only_fake_commands profile
  fake_command profile nvim '
    echo "nvim noise"
    [ "$1" = --startuptime ] || exit 0
    echo "000.010  000.010: --- NVIM STARTING ---" > "$2"
    exit 1'
  output="$(run_copy profile 'setup_report_dir
    collect_nvim_diagnostics || log WARN "collector failed"
    mv "$REPORT_DIR/logs" "$REPORT_DIR/../"' collect_nvim_diagnostics 2>&1)"
  assert_contains "$output" "Neovim diagnostics collected" || return
  assert_not_contains "$output" "Neovim Startup Profiling"
  assert_not_contains "$output" "nvim noise"
  profile="$(<"$SANDBOX/profile/logs/nvim_startuptime.log")"
  assert_contains "$profile" "NVIM STARTING" "Should keep the profile when nvim fails"
  assert_contains "$profile" "Startup profiling failed" "Should say that nvim failed"
}

# Some tools exit non-zero after good output, and head ends the ones that print a
# lot. Neither means that the tool is missing.
test_versions_name_only_missing_tools_as_not_found() {
  local RUN_HOME report
  local -a RUN_WITH
  private_home versions
  only_fake_commands versions
  fake_command versions screen 'echo "Screen version 4.00.03"; echo "more"; exit 1'
  fake_command versions wget 'yes "GNU Wget 1.25" | head -n 20000'
  fake_command versions java 'echo "openjdk 21" >&2'
  fake_command versions ssh 'echo "OpenSSH_10.2" >&2'
  fake_command versions eza 'echo "eza - a modern ls"; echo "v0.23.4"; echo "https://eza.rocks"'
  fake_command versions shellcheck 'echo "ShellCheck"; echo "version: 0.11.0"; echo "license: x"'
  fake_command versions docker-langserver 'echo "0.14.1"'
  fake_command versions yq 'echo "yq: broken" >&2; exit 1'
  fake_command versions python 'echo "Python 3.13.6"'
  fake_command versions fnm 'echo "fnm 1.39.0"'
  run_copy versions 'setup_report_dir
    collect_software_versions || log WARN "collector failed"
    mv "$REPORT_DIR/system" "$REPORT_DIR/../"' collect_software_versions \
    > "$SANDBOX/versions.log" 2>&1
  assert_file_exists "$COPY/system/versions.txt" || return
  report=$'\n'"$(<"$COPY/system/versions.txt")"$'\n'

  assert_contains "$report" $'\nscreen: Screen version 4.00.03\n\n'
  assert_contains "$report" $'\nwget: GNU Wget 1.25\ncurl: '
  assert_contains "$report" $'\njava: openjdk 21\n\n'
  assert_contains "$report" $'\nssh: OpenSSH_10.2\nopenssl: '
  assert_contains "$report" $'\neza: eza - a modern ls\nv0.23.4\ntree: '
  assert_contains "$report" $'\nshellcheck: ShellCheck\nversion: 0.11.0\nstylua: '
  assert_contains "$report" $'\ndockerfile-language-server: 0.14.1\n'
  assert_contains "$report" $'\npython: Python 3.13.6\nnode: not found\n'
  assert_contains "$report" $'\nrbenv: not found\nfnm: fnm 1.39.0\nrustup: '
  assert_contains "$report" $'\nyq: not found\n'
  assert_contains "$report" $'\nneovide: not found\n'
}

# In a home without a toolchain, rustup and the commands it stands in for first
# download one, unless this variable is 0.
test_report_does_not_install_a_rust_toolchain() {
  local RUN_HOME name record="$SANDBOX/rust_calls"
  local -a RUN_WITH
  private_home rust
  only_fake_commands rust
  for name in rustup rustc cargo; do
    fake_command rust "$name" \
      "echo \"$name \$1 \${RUSTUP_AUTO_INSTALL-unset}\" >>${(q)record}"
  done
  RUN_WITH=(env -u RUSTUP_AUTO_INSTALL "${RUN_WITH[@]}")
  run_copy rust 'setup_report_dir
    collect_software_versions || log WARN "collector failed"
    collect_terminal_info || log WARN "collector failed"' \
    collect_software_versions collect_terminal_info > "$SANDBOX/rust.log" 2>&1
  assert_file_exists "$record" || return
  assert_equals "$(sort -u "$record")" \
    $'cargo --version 0\nrustc --version 0\nrustup --version 0\nrustup show 0'
}

# Without zinit, the zshrc of this repository downloads it, unless this variable is
# set. Each shell of the report has to have it: two describe it, and two are timed.
test_report_does_not_install_zinit() {
  local RUN_HOME seen="$SANDBOX/zinit_seen"
  local -a RUN_WITH
  private_home zinit
  only_fake_commands zinit
  print -r -- "print -r -- \${DOTFILES_SKIP_ZINIT_INSTALL:-unset} >>${(q)seen}" \
    > "$RUN_HOME/.zshrc"
  RUN_WITH=(env -u DOTFILES_SKIP_ZINIT_INSTALL "${RUN_WITH[@]}")
  shell_report zinit
  assert_file_exists "$seen" || return
  assert_equals "$(<"$seen")" $'1\n1\n1\n1'
}

# On a machine without lazy.nvim or one of the plugins, the configuration of this
# repository downloads them, unless CI is true or git refuses to use the network. Only
# the health checks get the network back: one of Neovim's asks for the latest version.
test_report_does_not_install_neovim_plugins() {
  (( $+commands[nvim] )) || { skip "nvim is not installed"; return; }
  local RUN_HOME record="$SANDBOX/plugin_calls"
  local -a RUN_WITH
  private_home plugins
  only_fake_commands plugins
  real_command plugins nvim
  fake_command plugins git "case \"\$1 \$2\" in
    *planted) echo \"\$COLLECTOR \$1 \${CI-unset} \${GIT_ALLOW_PROTOCOL-unset}\" >>${(q)record} ;;
  esac"
  mkdir -p "$RUN_HOME/.config/nvim/lua/planted"
  print -r -- 'vim.fn.system({ "git", "clone", "planted" })' > "$RUN_HOME/.config/nvim/init.lua"
  print -r -- 'return { check = function() vim.fn.system({ "git", "ls-remote", "planted" }) end }' \
    > "$RUN_HOME/.config/nvim/lua/planted/health.lua"
  RUN_WITH=(env -u CI -u GIT_ALLOW_PROTOCOL "${RUN_WITH[@]}")
  run_copy plugins 'setup_report_dir
    export COLLECTOR=diagnostics
    collect_nvim_diagnostics || log WARN "collector failed"
    COLLECTOR=terminal
    collect_terminal_info || log WARN "collector failed"' \
    collect_nvim_diagnostics collect_terminal_info > "$SANDBOX/plugins.log" 2>&1
  assert_file_exists "$record" || return
  assert_equals "$(LC_ALL=C sort -u "$record")" \
    $'diagnostics clone true file\ndiagnostics ls-remote true unset\nterminal clone true file'
}

# The report has the user section of the git configuration.
test_git_report_does_not_name_the_user() {
  (( $+commands[git] )) || { skip "git is not installed"; return; }
  local RUN_HOME report
  local -a RUN_WITH
  private_home git
  only_fake_commands git
  real_command git git
  print -r -- $'[user]\n\tname = Planted Person\n\temail = planted@example.org' \
    > "$RUN_HOME/.gitconfig"
  print -r -- $'\tsigningkey = ssh-ed25519 AAAAplanted planted@box\n[core]\n\tpager = kept' \
    >> "$RUN_HOME/.gitconfig"
  # The runner names another file in GIT_CONFIG_GLOBAL.
  RUN_WITH=(env -u GIT_CONFIG_GLOBAL "${RUN_WITH[@]}")
  run_copy git 'setup_report_dir
    collect_terminal_info || log WARN "collector failed"
    cp "$REPORT_DIR/config/git_health.txt" "$REPORT_DIR/../"' \
    collect_terminal_info > "$SANDBOX/git.log" 2>&1
  assert_file_exists "$COPY/git_health.txt" || return
  report="$(<"$COPY/git_health.txt")"$'\n'
  assert_contains "$report" $'user.name=<REDACTED>\n'
  assert_contains "$report" $'user.email=<EMAIL>\n'
  assert_contains "$report" $'user.signingkey=<REDACTED>\n'
  assert_contains "$report" $'core.pager=kept\n'
  assert_not_contains "${(L)report}" "planted"
}

# Arch Linux has no hostname command.
test_raw_report_names_the_host_without_a_hostname_command() {
  local RUN_HOME
  local -a RUN_WITH
  private_home host
  only_fake_commands host
  fake_command host uname '[[ "$1" == -n ]] && echo box.example.org || echo Linux'
  run_copy host 'SANITIZE_OUTPUT=0
    setup_report_dir
    collect_system_info || log WARN "collector failed"
    cp "$REPORT_DIR/metadata.json" "$REPORT_DIR/system/system_info.txt" "$REPORT_DIR/../"' \
    collect_system_info > "$SANDBOX/host.log" 2>&1
  assert_contains "$(<"$COPY/metadata.json")" '"hostname": "box",'
  assert_contains "$(<"$COPY/system_info.txt")" $'\nHostname: box.example.org\n'
}

# The kernel, the environment and the logs of a Linux machine all name it.
test_archive_does_not_name_the_host() {
  local RUN_HOME report rc=0
  local -a RUN_WITH
  private_home named
  fake_command named uname 'case "$1" in
    -n) echo workbox7.example.org ;;
    -a) echo "Linux workbox7.example.org 6.8.0-41-generic #41-Ubuntu SMP x86_64 GNU/Linux" ;;
    -srvm) echo "Linux 6.8.0-41-generic #41-Ubuntu SMP x86_64" ;;
    *) echo Linux ;;
  esac'
  RUN_WITH+=(HOST=workbox7 HOSTNAME=workbox7.example.org)
  run_copy named '
    collect_logs() {
      print -r -- "Dec 27 10:00:01 workbox7 CRON[1]: from workbox7 workbox7.example.org" \
        | sanitize > "$REPORT_DIR/logs/system.log"
    }
    main' collect_system_info > "$SANDBOX/named.log" 2>&1 || rc=$?
  assert_success "$rc" || return
  unpack_report
  assert_empty "$(grep -rn workbox7 "$COPY/out")" "Should not name the host"
  report="$(<"$COPY/out/system/system_info.txt")"
  assert_contains "$report" $'\nHostname: <HOSTNAME>\n'
  assert_contains "$report" $'\nLinux 6.8.0-41-generic #41-Ubuntu SMP x86_64\n'
  assert_contains "$(<"$COPY/out/system/environment.txt")" $'\nHOSTNAME=<HOSTNAME>\n'
  assert_contains "$(<"$COPY/out/logs/system.log")" " CRON[1]: from "
}

test_reports_have_no_false_failures() {
  local RUN_HOME report file
  local -a RUN_WITH
  private_home cutoff
  only_fake_commands cutoff
  fake_command cutoff uname 'echo Darwin'
  fake_command cutoff fc-list 'yes "/Library/Fonts/Hack Nerd Font.ttf" | head -n 10000'
  fake_command cutoff ps 'yes "root 1 0.0 0.1 /sbin/launchd" | head -n 10000'
  fake_command cutoff lsof 'yes "launchd 1 root cwd DIR /" | head -n 10000'
  fake_command cutoff vm_stat 'yes "Pages free: 1." | head -n 10000'
  fake_command cutoff infocmp 'yes "am," | head -n 20000'
  fake_command cutoff brew 'echo "Warning: unlinked kegs" >&2; exit 1'
  fake_command cutoff npm 'echo "npm said: $1"; exit 1'
  fake_command cutoff node 'echo v26'
  fake_command cutoff python3 'echo "foo 1.0 requires bar"; [ "$1 $2" != "-m pip" ]'
  fake_command cutoff defaults 'echo "Font = Menlo"; exit 1'
  fake_command cutoff cargo 'echo "cargo 1.90"'
  fake_command cutoff cortex 'echo "cortex said: $1"; exit 1'
  fake_command cutoff wezterm 'echo "wezterm 1"'
  run_copy cutoff 'setup_report_dir
    collect_terminal_info || log WARN "collector failed"
    collect_debug_info || log WARN "collector failed"
    mv "$REPORT_DIR/config" "$REPORT_DIR/debug" "$REPORT_DIR/../"' \
    collect_terminal_info collect_debug_info > "$SANDBOX/cutoff.log" 2>&1

  # Usage: check_report <file> <text it has>
  check_report() {
    assert_file_exists "$COPY/$1" || return
    report="$(<"$COPY/$1")"
    assert_contains "$report" "$2" "$1 should have the output"
    [[ ! "$report" =~ 'Unable to|None found|not available|time limit' ]] \
      || fail "$1 should not report a failure: $MATCH"
  }
  check_report config/font_info.txt "Font = Menlo"
  check_report config/font_info.txt "Hack Nerd Font"
  check_report config/terminal.txt "am,"
  check_report config/brew_health.txt "unlinked kegs"
  check_report config/npm_health.txt "npm said: doctor"
  check_report config/npm_health.txt "npm said: cache"
  check_report config/python_health.txt "requires bar"
  check_report config/ai_tools_health.txt "cortex said: status"
  check_report config/ai_tools_health.txt "cortex said: health"
  check_report debug/processes.txt "/sbin/launchd"
  check_report debug/performance_metrics.txt "/sbin/launchd"
  check_report debug/performance_metrics.txt "Pages free"
  check_report debug/open_files.txt "launchd 1 root"
  unfunction check_report

  # What is missing is still named as missing.
  assert_contains "$(<"$COPY/config/rust_health.txt")" "rustup not available"
  assert_contains "$(<"$COPY/config/rust_health.txt")" "No cargo config found"
  assert_contains "$(<"$COPY/config/wezterm_info.txt")" "Config directory not found"
}

# cron, CI and `ssh host bugreport` set no TERM, and a container often no SHELL.
# The script runs with nounset, where such a variable ends the whole report.
test_reports_without_a_terminal() {
  local RUN_HOME report
  local -a RUN_WITH
  private_home no_terminal
  only_fake_commands no_terminal
  fake_command no_terminal tput 'echo "tput: No value for \$TERM" >&2; exit 2'
  RUN_WITH=(env -u TERM -u COLORTERM -u TERM_PROGRAM -u SHELL "${RUN_WITH[@]}")
  run_copy no_terminal 'setup_report_dir
    collect_system_info || log WARN "collector failed"
    collect_terminal_info || log WARN "collector failed"
    mv "$REPORT_DIR/system" "$REPORT_DIR/config" "$REPORT_DIR/../"' \
    collect_system_info collect_terminal_info > "$SANDBOX/no_terminal.log" 2>&1
  report="$(<"$SANDBOX/no_terminal.log")"
  assert_contains "$report" "System information collected"
  assert_contains "$report" "Terminal information and health checks collected"
  assert_not_contains "$report" "tput:" "Should not ask for the size of no terminal"

  assert_file_exists "$COPY/system/system_info.txt" || return
  assert_contains "$(<"$COPY/system/system_info.txt")" $'\nShell: not set\n'
  assert_file_exists "$COPY/config/terminal.txt" || return
  report="$(<"$COPY/config/terminal.txt")"
  assert_contains "$report" $'\nTERM: not set\n'
  assert_contains "$report" $'\nTerminal size: unknown\n'
  assert_contains "$report" $'\nColors: unknown\n'
}

# A command that runs into its time limit has often printed something useful.
test_time_limit_keeps_what_was_printed() {
  local RUN_HOME report
  local -a RUN_WITH
  private_home limit
  only_fake_commands limit
  fake_command limit timeout 'shift; "$@"; exit 124'
  fake_command limit uname 'echo Darwin'
  fake_command limit log 'echo "kernel: password=hunter2"; echo "kernel: last"'
  fake_command limit lsof 'echo "launchd 1 root cwd DIR /"'
  run_copy limit 'setup_report_dir
    collect_logs || log WARN "collector failed"
    collect_debug_info || log WARN "collector failed"
    mv "$REPORT_DIR/logs" "$REPORT_DIR/debug" "$REPORT_DIR/../"' \
    collect_logs collect_debug_info > "$SANDBOX/limit.log" 2>&1
  report="$(<"$COPY/logs/system.log")"
  assert_contains "$report" "kernel: password=<REDACTED>"
  assert_contains "$report" "kernel: last"
  assert_contains "$report" "time limit" "Should say that lines are missing"
  report="$(<"$COPY/debug/open_files.txt")"
  assert_contains "$report" "launchd 1 root"
  assert_contains "$report" "time limit" "Should say that lines are missing"
}

# Collect the shell diagnostics of $RUN_HOME. As in main, a command that fails
# inside the collector does not stop it.
shell_report() {
  run_copy "$1" '
      setup_report_dir
      collect_shell_diagnostics || log WARN "collector failed"
      cp "$REPORT_DIR/config/"{shell_env,zsh_config}.txt "$REPORT_DIR/../"
      cp "$REPORT_DIR/debug/shell_performance.txt" "$REPORT_DIR/../"' \
    collect_shell_diagnostics > "$SANDBOX/$1.log" 2>&1
}

test_shell_report_describes_the_interactive_shell() {
  has_timeout || { skip "timeout is not installed"; return; }
  local RUN_HOME
  local -a RUN_WITH
  private_home shell
  mkdir -p "$RUN_HOME/.local/share/zinit/"{zinit.git,plugins/owner---foo}
  # The rc file starts from nothing, as /etc may define some of these too.
  print -r -- 'echo rc-noise
    unalias -a; unfunction -m "*"
    alias a1=x a2=x a3=x a4=x a5=x
    f1() { :; }; f2() {
      :
    }
    typeset -A _comps=(git _git tmux _tmux ls _ls)
    zmodload zsh/mapfile
    setopt extended_glob' > "$RUN_HOME/.zshrc"

  RUN_WITH+=(ZINIT_HOME="$RUN_HOME/.local/share/zinit/zinit.git")
  shell_report shell_set
  local report="$(<"$COPY/shell_env.txt")" config="$(<"$COPY/zsh_config.txt")"
  assert_contains "$report" "Aliases: 5"
  assert_contains "$report" "Functions: 2"
  assert_contains "$report" "Completion functions: 3"
  assert_contains "$report" "owner---foo"
  assert_not_contains "$report" "zinit not installed"
  assert_contains "$config" "extendedglob"
  assert_contains "$config" "zsh/mapfile"
  assert_not_contains "$config" "errexit" "Should not list the options of the script"
  assert_not_contains "$report$config" "rc-noise"

  # Without ZINIT_HOME the default place counts, and a broken rc file is named.
  RUN_WITH=("${(@)RUN_WITH:#ZINIT_HOME=*}")
  print -r -- 'exit 3' > "$RUN_HOME/.zshrc"
  shell_report shell_unset
  report="$(<"$COPY/shell_env.txt")"
  assert_contains "$report" "owner---foo"
  assert_contains "$report" "Unable to start an interactive zsh"
  report="$(<"$COPY/shell_performance.txt")"
  assert_match "$report" $'Interactive shell:\n[^\n]* total\n' "Should time a shell that fails"
  assert_not_contains "$report" "not available"
}

# The theme switcher leaves its lock file behind: only the lock says that it runs.
test_theme_report_tells_a_held_lock_from_its_file() {
  zmodload zsh/system 2>/dev/null || { skip "zsh has no zsh/system module"; return; }
  local RUN_HOME
  local -a RUN_WITH
  private_home theme defaults
  local lock="$RUN_HOME/.cache/theme/theme-switch.lock"
  local -i lock_fd

  # Print the part of the report about the lock. Usage: lock_report <name>
  lock_report() {
    run_copy "$1" 'setup_report_dir
      collect_theme_info || log WARN "collector failed"
      cp "$REPORT_DIR/config/theme_info.txt" "$REPORT_DIR/../"' \
      collect_theme_info > "$SANDBOX/$1.log" 2>&1
    local report="$(<"$SANDBOX/$1/theme_info.txt")"
    print -r -- "${${report#*=== Switch Lock ===$'\n'}%%$'\n\n'*}"
  }

  assert_equals "$(lock_report lock_missing)" "no lock held (good)"
  mkdir -p "${lock:h}"
  : > "$lock"
  assert_equals "$(lock_report lock_left)" "no lock held (good)" "Should ignore a lock file at rest"

  zsystem flock -f lock_fd "$lock"
  assert_equals "$(lock_report lock_held)" "held: a theme switch is running"
  zsystem flock -u "$lock_fd"
  assert_equals "$(lock_report lock_released)" "no lock held (good)" "Should not keep the lock"

  if (( EUID != 0 )); then
    chmod 444 "$lock"
    assert_match "$(lock_report lock_denied)" $'^not writable[^\n]*:\n-r--r--r--.*switch.lock$' \
      "Should not call it held"
  fi
  unfunction lock_report
}

test_lsp_report_lists_configured_servers() {
  (( $+commands[nvim] )) || { skip "nvim is not installed"; return; }
  local RUN_HOME
  local -a RUN_WITH
  private_home lsp
  only_fake_commands lsp
  real_command lsp nvim
  mkdir -p "$RUN_HOME/.config/nvim/lua"
  print -r -- '
    vim.lsp.config("fake_ls", { cmd = { "fake_ls" }, filetypes = { "fake" } })
    vim.lsp.config("unused_ls", { cmd = { "unused_ls" }, filetypes = { "fake" } })
    vim.lsp.enable("fake_ls")' > "$RUN_HOME/.config/nvim/init.lua"
  local collect='setup_report_dir
    collect_terminal_info || log WARN "collector failed"
    cp "$REPORT_DIR/config/lsp_health.txt" "$REPORT_DIR/../"'
  run_copy lsp_plain "$collect" collect_terminal_info > "$SANDBOX/lsp_plain.log" 2>&1
  local report="$(<"$COPY/lsp_health.txt")"
  assert_contains "$report" "  - fake_ls"
  assert_not_contains "$report" "unused_ls" "Should list only enabled servers"
  assert_contains "$report" "lsp.log" "Should name the log file"
  assert_contains "$report" "Mason not available"
  assert_not_contains "$report" "deprecated"

  # Mason asks its registry on the network when it is loaded, so the report reads its directory.
  print -r -- 'io.open(vim.env.HOME .. "/mason-was-loaded", "w"):close()
    return { get_installed_package_names = function() return { "from-mason" } end }' \
    > "$RUN_HOME/.config/nvim/lua/mason-registry.lua"
  mkdir -p "$RUN_HOME/.local/share/nvim/mason/packages/stylua"
  run_copy lsp_mason "$collect" collect_terminal_info > "$SANDBOX/lsp_mason.log" 2>&1
  assert_contains "$(<"$COPY/lsp_health.txt")" "  - stylua"
  assert_empty "$(print -l "$RUN_HOME"/mason-was-loaded(N))" "Should not load Mason"
}

# A process for each line makes a run with long logs take minutes.
test_logs_are_sanitized_in_one_go_and_complete() {
  local RUN_HOME
  local -a RUN_WITH
  private_home logs log
  count_sed logs
  local state="$RUN_HOME/.local/state/nvim" cache="$RUN_HOME/.cache/nvim"
  mkdir -p "$state/logs" "$cache"
  {
    print -r -- "first line"
    repeat 4000 print -r -- "[ERROR] /Users/bob/x password=hunter2"
    print -r -- "last line"
  } > "$state/lsp.log"
  print -r -- "nested password=hunter2" > "$state/logs/lsp.log"
  print -r -- "cached password=hunter2" > "$cache/lsp.log"
  print -r -- "old" > "$state/startup_errors.log"
  print -r -- "stale" > "$state/other.log"
  touch -t 202001010000 "$state/startup_errors.log" "$state/other.log"

  run_copy logs 'setup_report_dir
    collect_logs || log WARN "collector failed"
    mv "$REPORT_DIR/logs" "$REPORT_DIR/../"' collect_logs > "$SANDBOX/logs.log" 2>&1
  assert_less_than "$(sed_calls logs)" 20 "Should not start sed for each line"

  local logs="$COPY/logs"
  local main="$(<"$logs/nvim_state/lsp.log")"
  assert_contains "$main" "last line"
  assert_contains "$main" "/Users/<USER>/x password=<REDACTED>"
  assert_not_contains "$main" "first line" "Should keep only the end of a long log"
  assert_equals "${#${(f)main}}" 2000
  assert_equals "$(<"$logs/nvim_state/logs/lsp.log")" "nested password=<REDACTED>"
  assert_equals "$(<"$logs/nvim_cache/lsp.log")" "cached password=<REDACTED>"
  assert_equals "$(<"$logs/nvim_state/startup_errors.log")" "old" "Should keep it at any age"
  [[ ! -e "$logs/nvim_state/other.log" ]] || fail "Should leave out a log from years ago"
}

# A process for each directory in PATH or fpath adds up.
test_directory_lists_are_sanitized_in_one_go() {
  local RUN_HOME i
  local -a RUN_WITH dirs
  private_home lists
  count_sed lists
  only_fake_commands lists
  for (( i = 1; i <= 60; i++ )); do dirs+=("$RUN_HOME/d$i"); done
  mkdir -p "${dirs[@]}"
  : > "$dirs[1]/tool"
  RUN_WITH+=(PATH="$SANDBOX/lists_bin:${(j.:.)dirs}" FPATH="${(j.:.)dirs}")
  run_copy lists 'setup_report_dir
    collect_system_info || log WARN "collector failed"
    collect_terminal_info || log WARN "collector failed"
    mv "$REPORT_DIR/system" "$REPORT_DIR/config" "$REPORT_DIR/../"' \
    collect_system_info collect_terminal_info > "$SANDBOX/lists.log" 2>&1

  assert_match "$(<"$COPY/system/path_info.txt")" "lists_home/d1: +1 executables"
  assert_match "$(<"$COPY/system/path_info.txt")" "lists_home/d60: +0 executables"
  assert_match "$(<"$COPY/config/zsh_completions.txt")" "lists_home/d1: +1 files"
  assert_less_than "$(sed_calls lists)" 50 "Should not start sed for each directory"
}

# Cutting a log can remove the BEGIN line that marks what follows as a key.
test_log_cut_inside_a_private_key() {
  local RUN_HOME label="RSA $PEM_LABEL"
  local -a RUN_WITH
  private_home cut log
  local state="$RUN_HOME/.local/state/nvim"
  mkdir -p "$state"
  {
    print -r -- "-----BEGIN $label-----"
    repeat 20 print -r -- "MIIshort"
    print -r -- "-----END $label-----"
    repeat 1990 print -r -- "line"
  } > "$state/lsp.log"
  run_copy cut 'setup_report_dir
    collect_logs || log WARN "collector failed"
    mv "$REPORT_DIR/logs" "$REPORT_DIR/../"' collect_logs > "$SANDBOX/cut.log" 2>&1
  local main="$(<"$COPY/logs/nvim_state/lsp.log")"
  assert_contains "$main" "END $label" "Should cut inside the key"
  assert_not_contains "$main" "MIIshort"
}

test_closing_message_matches_the_archive() {
  local output archive rc=0
  output="$(run_copy message_raw 'main --no-sanitize' 2>&1)" || rc=$?
  assert_success "$rc" || return
  assert_not_contains "$output" "has been sanitized"
  assert_not_contains "$output" "You can now share"
  assert_contains "$output" "do not share"
  assert_not_contains "$output" "Errors/warnings found"

  output="$(run_copy message_clean 'main' 2>&1)" || rc=$?
  assert_success "$rc" || return
  assert_contains "$output" "has been sanitized"
  assert_not_contains "$output" "WARNING"
  assert_not_contains "$output" "Omitted"
  archive="$(print -l "$SANDBOX"/message_clean/dotfiles_bugreport_*.tar.gz(N:A))"
  assert_not_empty "$archive" || return
  assert_contains "$output" "$archive" "Should print the full path of the archive"
}

run_test_functions
rm -rf "$SANDBOX"
run_tests
