#!/usr/bin/env zsh
# Unit tests for installer.zsh — the sha256-verified download+run helper.
# This is the most security-sensitive lib module (it executes downloaded
# scripts), and it previously had zero coverage. All tests are offline:
# the network fetch is mocked, fixtures live under TEST_TMP_DIR.

source "${0:A:h:h:h}/lib/test_helpers.zsh"

# Source the library under test
source "${DOTFILES_DIR}/src/lib/installer.zsh"

# ============================================================================
# Test Fixtures
# ============================================================================

FIXTURES="$TEST_TMP_DIR/installer_test_$$"
mkdir -p "$FIXTURES"

# Sandbox the module's config lookup
INSTALLER_URLS_JSON="$FIXTURES/urls.json"

# A fake bootstrap script that proves execution by writing a marker file
MARKER="$FIXTURES/executed.marker"
GOOD_SCRIPT="$FIXTURES/good.sh"
print -r -- "touch '$MARKER'" > "$GOOD_SCRIPT"
# Portable sha256 (macOS ships shasum, minimal Linux images only sha256sum —
# the Arch e2e container has no perl/shasum)
if command -v shasum >/dev/null 2>&1; then
  GOOD_SHA="$(shasum -a 256 "$GOOD_SCRIPT" | awk '{print $1}')"
else
  GOOD_SHA="$(sha256sum "$GOOD_SCRIPT" | awk '{print $1}')"
fi

# A tampered variant (different content, therefore different sha)
EVIL_SCRIPT="$FIXTURES/evil.sh"
print -r -- "touch '$MARKER'; echo tampered" > "$EVIL_SCRIPT"

# urls.json: one fully pinned entry, one rolling-CDN (null sha) entry
cat > "$INSTALLER_URLS_JSON" <<EOF
{
  "installers": {
    "pinned": "https://example.invalid/pinned.sh",
    "pinned_sha256": "$GOOD_SHA",
    "rolling": "https://example.invalid/rolling.sh",
    "rolling_sha256": null,
    "nokey": "https://example.invalid/nokey.sh",
    "malformed": "https://example.invalid/malformed.sh",
    "malformed_sha256": "${GOOD_SHA%?}"
  }
}
EOF

# Mock the network: _installer_fetch copies whatever MOCK_FETCH_SRC points at.
# (The real fetch enforces --proto =https, so file:// fixtures can't be used.)
MOCK_FETCH_SRC="$GOOD_SCRIPT"
_installer_fetch() {
  cp "$MOCK_FETCH_SRC" "$2"
}

# ============================================================================
# Tests
# ============================================================================

test_verify_sha_match() {
  if _installer_verify_sha "$GOOD_SCRIPT" "$GOOD_SHA"; then
    pass
  else
    fail "matching sha256 should verify"
  fi
}

test_verify_sha_mismatch() {
  local out
  out=$(_installer_verify_sha "$GOOD_SCRIPT" "0000000000000000000000000000000000000000000000000000000000000000" 2>&1)
  if assert_failure $? && assert_contains "$out" "mismatch"; then
    pass
  fi
}

test_run_missing_url_fails() {
  local out
  out=$(installer_run does-not-exist sh 2>&1)
  if assert_failure $? && assert_contains "$out" "no URL configured"; then
    pass
  fi
}

test_run_verified_executes() {
  rm -f "$MARKER"
  MOCK_FETCH_SRC="$GOOD_SCRIPT"
  local out
  out=$(installer_run pinned zsh 2>&1)
  local rc=$?
  if assert_success $rc && assert_file_exists "$MARKER" \
    && assert_contains "$out" "sha256 verified"; then
    pass
  fi
}

test_run_tampered_download_aborts_before_execution() {
  rm -f "$MARKER"
  # sha in urls.json pins the GOOD script, but the "network" delivers EVIL
  MOCK_FETCH_SRC="$EVIL_SCRIPT"
  local out
  out=$(installer_run pinned zsh 2>&1)
  local rc=$?
  MOCK_FETCH_SRC="$GOOD_SCRIPT"
  if assert_failure $rc && assert_contains "$out" "mismatch"; then
    if [[ -f "$MARKER" ]]; then
      fail "tampered script was EXECUTED despite sha mismatch"
    else
      pass
    fi
  fi
}

test_run_null_sha_executes_with_warning() {
  rm -f "$MARKER"
  MOCK_FETCH_SRC="$GOOD_SCRIPT"
  local out
  out=$(installer_run rolling zsh 2>&1)
  local rc=$?
  if assert_success $rc && assert_file_exists "$MARKER" \
    && assert_contains "$out" "no configured sha256"; then
    pass
  fi
}

# Leaving the hash out by accident must not look like opting out of it.
test_run_without_a_usable_sha_entry_fails_before_download() {
  rm -f "$MARKER"
  local name out rc
  for name in nokey malformed; do
    rc=0
    out=$(MOCK_FETCH_SRC=/nonexistent installer_run "$name" zsh 2>&1) || rc=$?
    assert_failure $rc "$name" && assert_contains "$out" "sha256" "$name" \
      && assert_not_contains "$out" "failed to download" "$name" || return 1
  done
  assert_contains "$(installer_run nokey zsh 2>&1)" "no sha256 entry for 'nokey'" || return 1
  [[ ! -f "$MARKER" ]] || fail "an unverified script was executed"
}

test_every_real_installer_states_its_sha() {
  local bad
  bad=$(jq -r '.installers as $all | $all | keys[] | select(endswith("_sha256") | not)
    | . + "_sha256" as $key
    | select(($all | has($key) | not)
        or ($all[$key] | . != null and (test("^[0-9a-f]{64}$") | not)))' \
    "$DOTFILES_DIR/config/urls.json") || { fail "cannot read config/urls.json"; return; }
  assert_empty "$bad" "installers with no sha256 and no explicit null"
}

# ============================================================================
# Download and arguments
# ============================================================================

# Entries without a hash rely on these flags alone. curl is a function here, and sourcing
# the library again in the subshell replaces the mock with the real _installer_fetch.
test_fetch_allows_only_https_with_tls_1_2() {
  local calls="$FIXTURES/curl.args" dest="$FIXTURES/fetched file"
  local url="https://example.invalid/rolling.sh"
  rm -f "$calls"
  (
    source "$DOTFILES_DIR/src/lib/installer.zsh"
    curl() { print -rl -- "$@" >"$calls"; }
    _installer_fetch "$url" "$dest"
  )
  assert_success $? && assert_file_exists "$calls" "curl was not called" || return 1

  local -a args=("${(@f)$(<"$calls")}")
  assert_equals "${args[${args[(I)--proto]} + 1]}" "=https" "--proto" || return 1
  local flag
  for flag in --tlsv1.2 --fail; do
    assert_not_equals "${args[(I)$flag]}" 0 "curl gets no $flag" || return 1
  done
  assert_equals "${args[${args[(I)--output]} + 1]}" "$dest" "--output" \
    && assert_equals "${args[-1]}" "$url" "the last argument" \
    && assert_equals "${args[${args[(I)--max-time]} + 1]}" 60 "--max-time" || return 1

  # install.sh allows a release archive more time.
  (
    source "$DOTFILES_DIR/src/lib/installer.zsh"
    curl() { print -rl -- "$@" >"$calls"; }
    _installer_fetch "$url" "$dest" 600
  )
  args=("${(@f)$(<"$calls")}")
  assert_equals "${args[${args[(I)--max-time]} + 1]}" 600 "--max-time with a limit"
}

test_fetch_reports_a_failed_download() {
  local rc=0
  (
    source "$DOTFILES_DIR/src/lib/installer.zsh"
    curl() { return 22; }
    _installer_fetch "https://example.invalid/rolling.sh" "$FIXTURES/unused"
  ) || rc=$?
  assert_equals $rc 22
}

# A transfer that breaks off can leave a runnable part of the script behind. The entry
# without a hash is the one where nothing else would stop it.
test_run_does_not_execute_a_failed_download() {
  rm -f "$MARKER"
  local out rc=0
  out=$(
    _installer_fetch() { cp "$GOOD_SCRIPT" "$2"; return 1; }
    installer_run rolling zsh 2>&1
  ) || rc=$?
  assert_equals $rc 1 && assert_contains "$out" "failed to download" || return 1
  [[ ! -f "$MARKER" ]] || fail "a failed download was executed"
}

# `-- -y` keeps the starship installer from waiting for an answer.
test_run_passes_the_arguments_to_the_script() {
  local script="$FIXTURES/args.sh" received="$FIXTURES/received" out
  print -r -- "print -rl -- \"\$@\" >${(qq)received}" >"$script"
  rm -f "$received"
  out=$(MOCK_FETCH_SRC="$script" installer_run rolling zsh -- -y "two words" 2>&1)
  assert_success $? "$out" && assert_file_exists "$received" \
    && assert_equals "$(<"$received")" $'-y\ntwo words'
}

# ============================================================================
# Traps and temp files
# ============================================================================

# Run code that calls installer_run directly, in a script with the strict mode of
# install.sh. A call in $(...) could not show what is left behind in the caller.
# Sets RC and OUT. Downloads land in $FIXTURES/tmp, the fetched copy of $SCRIPT.
run_caller() {
  local script="$FIXTURES/caller.zsh"
  mkdir -p "$FIXTURES/tmp"
  rm -f "$FIXTURES/downloads"
  print -rl -- 'trap - INT TERM  # a background job starts with INT ignored
set -euo pipefail
source $LIB/installer.zsh
INSTALLER_URLS_JSON=$FIXTURES/urls.json
_installer_fetch() {
  print -r -- "$2" >>$FIXTURES/downloads
  [[ -n $SCRIPT ]] && cp $SCRIPT $2
}
mktemp() { command mktemp $FIXTURES/tmp/installer.XXXXXX; }' "$1" >"$script"
  RC=0
  OUT=$(env -i PATH="$PATH" HOME="$FIXTURES" LIB="$DOTFILES_DIR/src/lib" FIXTURES="$FIXTURES" \
    SCRIPT="$2" zsh -f "$script" 2>&1 </dev/null) || RC=$?
}

# The download went to the watched directory and is gone again.
assert_no_download_left() {
  assert_file_exists "$FIXTURES/downloads" "$1: nothing was downloaded" || return 1
  local -a left=("$FIXTURES"/tmp/*(N))
  assert_empty "${left[*]}" "$1: temp file left behind"
}

# The file is run as a script, so nobody else may guess its name or write to it. The other
# tests here replace mktemp to watch its directory; this one runs the real call.
test_the_download_goes_to_a_private_file_with_a_new_name() {
  local seen="$FIXTURES/download.stat" out
  rm -f "$seen"
  zmodload -F zsh/stat b:zstat || return 1
  repeat 2; do
    out=$(
      cd "$FIXTURES"  # where a relative path would end up
      _installer_fetch() {
        print -r -- "$(zstat -o +mode "$2") $2" >>"$seen"
        cp "$GOOD_SCRIPT" "$2"
      }
      installer_run pinned zsh 2>&1
    )
    assert_success $? "$out" || return 1
  done
  local -a downloads=("${(@f)$(<"$seen")}")
  assert_match "${downloads[1]}" '^0100600 /' "mode and path before the download" \
    && assert_not_equals "${downloads[1]}" "${downloads[2]}" "the names of two runs"
}

test_run_returns_the_status_of_the_script() {
  print -r -- 'exit 5' >"$FIXTURES/exit5.sh"
  run_caller 'installer_run pinned zsh; print "status $?"' "$GOOD_SCRIPT"
  assert_success $RC "$OUT" && assert_contains "$OUT" "status 0" || return 1
  run_caller 'installer_run rolling zsh || print "status $?"' "$FIXTURES/exit5.sh"
  assert_contains "$OUT" "status 5"
}

test_run_leaves_the_traps_of_the_caller_alone() {
  run_caller 'trap "print caller-int" INT
trap >$FIXTURES/before
installer_run pinned zsh
trap >$FIXTURES/after
kill -INT $$' "$GOOD_SCRIPT"
  assert_equals "$(<"$FIXTURES/after")" "$(<"$FIXTURES/before")" \
    && assert_contains "$OUT" "caller-int"
}

test_interrupt_after_a_run_ends_the_caller() {
  local signal
  for signal in INT TERM; do
    run_caller "installer_run pinned zsh; print ran; kill -$signal \$\$; print survived" \
      "$GOOD_SCRIPT"
    assert_failure $RC "$signal" && assert_contains "$OUT" "ran" \
      && assert_not_contains "$OUT" "survived" "$signal" || return 1
  done
}

test_interrupt_during_a_run_ends_the_caller_and_cleans_up() {
  local signal expected
  for signal expected in INT 130 TERM 143; do
    print -r -- "kill -$signal \$PPID" >"$FIXTURES/interrupt.sh"
    run_caller 'installer_run rolling zsh || :; print survived' "$FIXTURES/interrupt.sh"
    assert_equals $RC $expected "$signal" && assert_not_contains "$OUT" "survived" "$signal" \
      && assert_no_download_left "$signal" || return 1
  done
}

test_no_temp_file_is_left() {
  run_caller 'installer_run pinned zsh' "$GOOD_SCRIPT"
  assert_success $RC "$OUT" && assert_no_download_left "success" || return 1
  run_caller 'installer_run pinned zsh' "$EVIL_SCRIPT"
  assert_failure $RC && assert_no_download_left "sha mismatch" || return 1
  run_caller 'installer_run pinned zsh' ""
  assert_failure $RC && assert_contains "$OUT" "failed to download" \
    && assert_no_download_left "failed download"
}

# ============================================================================
# Run Tests
# ============================================================================

run_test_functions
run_tests
