#!/usr/bin/env zsh
# Unit tests for src/scripts/censor-env

TEST_DIR="$(cd "$(dirname "$(dirname "$(dirname "$0")")")" && pwd)"
DOTFILES_DIR="$(dirname "$TEST_DIR")"

export TEST_TMP_DIR="${TEST_TMP_DIR:-/tmp/dotfiles_test_$$}"
mkdir -p "$TEST_TMP_DIR"

source "${TEST_DIR}/lib/test_helpers.zsh"

readonly CENSOR_ENV="${DOTFILES_DIR}/src/scripts/censor-env"

# ============================================================================
# Existence and CLI surface
# ============================================================================

test_censor_env_exists() {
  test_case "censor-env script exists"
  assert_file_exists "$CENSOR_ENV" && pass
}

test_censor_env_executable() {
  test_case "censor-env is executable"
  assert_executable "$CENSOR_ENV" && pass
}

test_censor_env_help_flag() {
  test_case "censor-env --help prints usage"
  local out
  out=$("$CENSOR_ENV" --help 2>&1) || true
  if [[ "$out" == *"Usage"* ]]; then
    pass
  else
    fail "Expected 'Usage' in --help output: $out"
  fi
}

test_censor_env_h_flag() {
  test_case "censor-env -h prints usage"
  local out
  out=$("$CENSOR_ENV" -h 2>&1) || true
  if [[ "$out" == *"Usage"* ]]; then
    pass
  else
    fail "Expected 'Usage' in -h output: $out"
  fi
}

# ============================================================================
# Censoring behavior
# ============================================================================

# Run censor-env with only PATH, HOME and the given variables. Sets OUT and RC.
# Usage: censor NAME=value ...
censor() {
  RC=0
  OUT="$(env -i HOME=/tmp PATH=/usr/bin:/bin "$@" "$CENSOR_ENV" 2>&1)" || RC=$?
}

# Check the line for one variable, which must show nothing but <expected>.
# Usage: assert_censored NAME <value> <expected>
assert_censored() {
  censor "$1=$2"
  assert_success "$RC" "censor-env should succeed for $1" || return
  local -a lines=("${(@M)${(@f)OUT}:#$1=*}")
  assert_equals "${(F)lines}" "$1=$3"
}

# One name for each word that marks a secret, which no other word matches, so that
# losing any of them fails here. The value alone does not look like a secret.
test_censors_by_name() {
  test_case "censor-env hides the whole value of a variable with a secret name"
  local before=$FAILED value="${(l:12::Qw7:)}" name
  for name in FOO_KEY SECRET_VALUE TOKEN_VALUE PASSWORD_OLD DB_PASSWD PASSPHRASE \
    CREDENTIAL_ID PWD_OLD SMTP_PASS_OLD GITHUB_PAT AUTH_HEADER AUTHORIZATION_OLD \
    APP_COOKIE AWS_SESSION SLACK_WEBHOOK SENTRY_DSN; do
    assert_censored "$name" "$value" "<REDACTED>"
  done
  for name in API_KEY GITHUB_TOKEN DB_PASSWORD AWS_SECRET DJANGO_SECRET_KEY MYKEY PGPASS \
    npm_config_token; do
    assert_censored "$name" "$value" "<REDACTED>"
  done
  assert_censored SECRET_KEY_BASE "$value==" "<REDACTED>"
  assert_censored A_KEY "abc=$value=ghi" "<REDACTED>"
  assert_censored AUTH_HEADER "Bearer $value" "<REDACTED>"
  (( FAILED > before )) || pass
}

test_censors_multiline_secret() {
  test_case "censor-env hides every line of a multi-line value"
  local before=$FAILED key=$'-----BEGIN RSA PRIVATE KEY-----\nMIIshort\nline2+leak'
  assert_censored SSH_PRIVATE_KEY "$key" "<REDACTED>"
  assert_not_contains "$OUT" "leak"
  assert_censored NEUTRAL_NAME "$key" "<REDACTED_KEY>"
  assert_not_contains "$OUT" "leak"
  (( FAILED > before )) || pass
}

test_censors_secret_inside_value() {
  test_case "censor-env hides a secret inside the value of a neutral variable"
  local before=$FAILED value="${(l:12::Qw7:)}"
  assert_censored DATABASE_URL "postgres://admin:$value@db/x" "postgres://<REDACTED>@db/x"
  assert_censored CACHE "redis://:$value@10.0.0.1:6379" "redis://<REDACTED>@<IP>:6379"
  assert_censored OPENAI "sk-ant-$value" "<REDACTED_TOKEN>"
  assert_censored OTHER "ghp_$value" "<REDACTED_TOKEN>"
  assert_censored HEADER "Authorization: Basic $value" "Authorization:<REDACTED>"
  assert_censored HEADER "x bearer $value" "x bearer <REDACTED>"
  assert_censored HOOK "https://hooks.slack.com/services/T0/$value" "https://<REDACTED>"
  assert_censored JAVA_OPTS "-Ddb.password=$value" "-Ddb.password=<REDACTED>"
  assert_censored CONN "Server=db;Pwd=$value;" "Server=db;Pwd=<REDACTED>"
  (( FAILED > before )) || pass
}

# One value for each vendor's key format. They are shorter than the long tokens
# that are hidden in any case, and generated, so that no line here looks like a key.
test_censors_vendor_tokens() {
  test_case "censor-env hides a token with a vendor's prefix in a neutral variable"
  local before=$FAILED token
  for token in "sk-${(l:12::Qw7:)}" "ghp_${(l:12::Qw7:)}" "github_pat_${(l:12::Qw7:)}" \
    "glpat-${(l:12::Qw7:)}" "npm_${(l:20::Qw7:)}" "hf_${(l:20::Qw7:)}" "AIza${(l:30::Qw7:)}" \
    "eyJ${(l:12::Qw7:)}.${(l:12::Qw7:)}" "AKIA${(l:16::QW7:)}" "xoxb-${(l:12::Qw7:)}" \
    "sk_live_${(l:12::Qw7:)}"; do
    assert_censored NEUTRAL_NAME "$token" "<REDACTED_TOKEN>"
  done
  (( FAILED > before )) || pass
}

test_censors_personal_data() {
  test_case "censor-env hides user names, addresses and long tokens in neutral variables"
  local before=$FAILED
  assert_censored RANDOM_VAR "${(l:50::Zx9Kq4:)}" "<REDACTED_TOKEN>"
  assert_censored HOME "/Users/testuser" "/Users/<USER>"
  assert_censored WORKDIR "/home/testuser/x" "/home/<USER>/x"
  assert_censored CONTACT "user@example.com" "<EMAIL>"
  assert_censored SERVER "192.168.1.42" "<IP>"
  (( FAILED > before )) || pass
}

test_keeps_readable_values() {
  test_case "censor-env keeps values that are not secret"
  local before=$FAILED
  assert_censored PATH "/usr/bin:/bin" "/usr/bin:/bin"
  assert_censored MANPATH "/usr/share/man" "/usr/share/man"
  assert_censored KEYTIMEOUT "1" "1"
  assert_censored MY_PROJECT "hello-world" "hello-world"
  assert_censored GIT_AUTHOR_NAME "someone" "someone"
  assert_censored MULTI $'one\ntwo' 'one\ntwo'
  # bash sets PWD to the directory that it starts in
  cd / && assert_censored PWD "/" "/"
  local long="projects/a-long-directory-name/with-another-level"
  assert_censored WORKDIR "/Users/bob/$long" "/Users/<USER>/$long"
  (( FAILED > before )) || pass
}

test_rejects_unknown_option() {
  test_case "censor-env rejects an unknown option without printing anything else"
  local before=$FAILED out rc=0
  out="$(env -i PATH=/usr/bin:/bin MARKER=present "$CENSOR_ENV" --bogus 2>&1)" || rc=$?
  assert_failure "$rc"
  assert_contains "$out" "--bogus"
  assert_not_contains "$out" "MARKER"
  (( FAILED > before )) || pass
}

# --copy must hand the censored text to the clipboard, never the raw one.
test_copy_is_censored() {
  test_case "censor-env --copy copies the censored text"
  local before=$FAILED bin="$TEST_TMP_DIR/censor_bin"
  mkdir -p "$bin"
  print -r -- $'#!/bin/sh\ncat > "$0.out"' > "$bin/pbcopy"
  chmod +x "$bin/pbcopy"
  env -i PATH="$bin:/usr/bin:/bin" A_KEY=hunter2 "$CENSOR_ENV" --copy > /dev/null 2>&1
  local copied="$(<"$bin/pbcopy.out")"
  assert_contains "$copied" "A_KEY=<REDACTED>"
  assert_not_contains "$copied" "hunter2"
  (( FAILED > before )) || pass
}

# ============================================================================
# Run tests
# ============================================================================

test_suite "censor-env script" \
  test_censor_env_exists \
  test_censor_env_executable \
  test_censor_env_help_flag \
  test_censor_env_h_flag \
  test_censors_by_name \
  test_censors_multiline_secret \
  test_censors_secret_inside_value \
  test_censors_vendor_tokens \
  test_censors_personal_data \
  test_keeps_readable_values \
  test_rejects_unknown_option \
  test_copy_is_censored

run_tests
