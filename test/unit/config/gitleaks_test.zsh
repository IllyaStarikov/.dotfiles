#!/usr/bin/env zsh
# Unit tests for .gitleaks.toml and .gitleaksignore
#
# Scans generated keys with the repo's configuration, in the kinds of file where a real one
# could end up, and then the committed tree and the old commits in .gitleaksignore. The keys are
# put together at run time, so that no scanner finds one in this file.

source "$DOTFILES_DIR/test/lib/test_helpers.zsh"

command -v gitleaks >/dev/null || skip_file "gitleaks is not installed"

readonly CONFIG="$DOTFILES_DIR/.gitleaks.toml"
readonly PAT="gh""p_"
readonly CHARS="k7Qz9RtVx2LmP4wYb8NcJ5hG3dFs6CaEr1Vo0KiB"

# Scan a directory. Sets FOUND to the reported paths below it and OUTPUT to what was printed.
# Usage: scan <directory>
scan() {
  local report="$TEST_TMP_DIR/report.json"
  OUTPUT="$(gitleaks dir "$1" --config "$CONFIG" --no-banner --no-color --verbose --redact \
    --exit-code 0 --report-format json --report-path "$report" 2>&1)" || return
  FOUND=("${(@f)$(jq -r '.[].File' "$report")}")
  FOUND=("${(@)FOUND##*${1:t}/}")
}

# Usage: write_file <path below the scanned directory> <content>
write_file() {
  mkdir -p "$KEYS/${1:h}"
  print -r -- "$2" >"$KEYS/$1"
}

test_keys_are_reported_wherever_they_are() {
  typeset -g KEYS="$TEST_TMP_DIR/keys"
  local -a FOUND
  local OUTPUT word file

  for file in src/cortex/cortex/providers/x.py config/cortex/x.yaml template/x.sh \
    test/unit/x_test.zsh README.md .env.example; do
    write_file "$file" "value = \"$PAT${CHARS[1,36]}\""
  done
  # A key that happens to contain a common word is still a key.
  for word in example sample test demo user root admin; do
    write_file "words/$word.py" "value = \"$PAT${CHARS[1,16]}$word${CHARS[17,36-$#word]}\""
  done
  write_file words/stripe.py "value = \"sk_""live_${CHARS[1,10]}user${CHARS[11,20]}\""
  write_file words/pem.key "-----BEGIN ""PRIVATE KEY-----
${CHARS}user${CHARS}
-----END ""PRIVATE KEY-----"

  scan "$KEYS" || { fail "The scan did not run: $OUTPUT"; return; }
  for file in "$KEYS"/**/*(D.); do
    file="${file#$KEYS/}"
    (( ${FOUND[(Ie)$file]} )) || fail "The key in $file is not reported"
  done
}

test_redacted_output_shows_no_key() {
  typeset -g KEYS="$TEST_TMP_DIR/redacted"
  local -a FOUND
  local OUTPUT
  write_file settings.sh "api_key = \"$CHARS\""
  write_file token.sh "auth_token = \"$CHARS\""

  scan "$KEYS" || { fail "The scan did not run: $OUTPUT"; return; }
  assert_contains "$OUTPUT" "settings.sh"
  assert_not_contains "$OUTPUT" "$CHARS"
}

test_committed_tree_has_no_finding() {
  local -a FOUND
  local OUTPUT tree="$TEST_TMP_DIR/tree"
  git -C "$DOTFILES_DIR" rev-parse -q --verify HEAD >/dev/null 2>&1 \
    || { skip "not a git checkout"; return; }
  mkdir -p "$tree"
  git -C "$DOTFILES_DIR" archive HEAD | tar -xf - -C "$tree"
  assert_file_exists "$tree/README.md" || return

  scan "$tree" || { fail "The scan did not run: $OUTPUT"; return; }
  assert_empty "$FOUND" "Findings in the commit. Mark a false one with gitleaks:allow"
}

# An entry hides one line of one commit. Without a finding it is a typing error, or left over.
test_every_ignored_finding_exists() {
  local commit report="$TEST_TMP_DIR/ignored.json"
  local -a listed
  local -aU commits
  listed=("${(@f)$(grep -v -e '^#' -e '^$' "$DOTFILES_DIR/.gitleaksignore")}")
  commits=("${(@)listed%%:*}")
  for commit in "${commits[@]}"; do
    git -C "$DOTFILES_DIR" cat-file -e "$commit^{commit}" 2>/dev/null \
      || { skip "the history is not here"; return; }
  done

  # gitleaks reads the ignore file of the scanned directory too, whatever the option says. All
  # directories of the checkout have the same history.
  gitleaks git "$DOTFILES_DIR/src" --gitleaks-ignore-path "$TEST_TMP_DIR" --config "$CONFIG" \
    --log-opts="--no-walk $commits" --log-level error --no-banner --redact --exit-code 0 \
    --report-format json --report-path "$report" || { fail "The scan did not run"; return; }
  assert_equals "$(jq -r '.[].Fingerprint' "$report" | sort)" "${(F)${(@o)listed}}"
}

run_test_functions
run_tests
