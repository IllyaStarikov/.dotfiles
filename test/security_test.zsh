#!/usr/bin/env zsh
# Security tests: keys, secrets, downloads, evaluated text and permissions in this checkout.
# TEST_SIZE: medium
#
# Each scan is a function that takes a repository, because the tests also run it on a small one
# with something to find: a scan that finds nothing anywhere looks just like a clean checkout.
# A scan prints what it found and returns non-zero only when it could not look.

source "${TEST_DIR}/lib/framework.zsh"

# ============================================================================
# SCANS
# ============================================================================

# The first line of a private key, when nothing or the key itself comes after it. Text about
# such lines, for example in a test, goes on with something else.
readonly KEY_LINE='-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY( BLOCK)?-----'\
'([[:space:]]*$|(\\n|\\r)*[A-Za-z0-9+/=]{40})'

# Print the private keys in a repository, in all files that git tracks or could add.
find_private_keys() {
  git -C "$1" grep --untracked -nIE -e "$KEY_LINE" -- .
  (( $? <= 1 ))
}

# Print the secrets that gitleaks reports in src, without their values.
find_secrets() {
  local output rc
  # gitleaks reports a directory that does not exist as clean.
  [[ -d "$1/src" ]] || { echo "No such directory: $1/src" >&2; return 1; }
  # gitleaks exits with 1 for its own errors, so leaks get a status of their own.
  output="$(gitleaks dir "$1/src" --config "$DOTFILES_DIR/.gitleaks.toml" --no-banner \
    --no-color --redact --verbose --exit-code 9 2>&1)"
  rc=$?
  (( rc == 0 )) || print -r -- "$output"
  (( rc == 0 || rc == 9 ))
}

# Set `reply` to the shell scripts in src, relative to the repository. Most scripts have no
# extension and are recognized by their #! line. The files in src/zsh need neither.
shell_scripts() {
  local repo="$1" listing file first
  listing="$(git -C "$repo" ls-files -z --cached --others --exclude-standard -- src)" || return
  reply=()
  for file in "${(@0)listing}"; do
    [[ -f "$repo/$file" && "$file" != *.md ]] || continue
    if [[ "$file" != (*.(sh|zsh|bash)|src/zsh/*) ]]; then
      first=""
      IFS= read -r first <"$repo/$file"
      [[ "$first" == '#!'*[/\ ](|ba|z)sh(|\ *) ]] || continue
    fi
    reply+=("$file")
  done
  (( ${#reply} )) || { echo "No shell script in $repo/src" >&2; return 1; }
}

# Print the lines of all shell scripts that match a pattern, as path:line:text. Comments are
# left out, and a command that goes on after a backslash is one line.
# Usage: scan_scripts <repository> <extended regular expression>...
scan_scripts() {
  local repo="$1"
  local -a reply rc
  shift
  shell_scripts "$repo" || return
  (
    cd "$repo" || exit
    LC_ALL=C awk '
      FNR == 1 { start = 0; text = "" }
      !start && /^[[:space:]]*#/ { next }
      { if (!start) start = FNR; text = text $0 }
      sub(/\\$/, " ", text) { next }
      { print FILENAME ":" start ":" text; start = 0; text = "" }
    ' "${reply[@]}" | LC_ALL=C grep -E -e "${(j:|:)@}"
    rc=("${pipestatus[@]}")
    (( rc[1] == 0 && rc[2] <= 1 ))
  )
}

# Print downloads that skip the certificate check or do not use TLS.
find_insecure_downloads() {
  scan_scripts "$1" \
    'curl[^|;]*[[:space:]]--insecure' \
    'curl[^|;]*[[:space:]]-[a-zA-Z]*k([[:space:]]|$)' \
    'wget[^|;]*[[:space:]]--no-check-certificate' \
    "(curl|wget)[^|;]*[[:space:]\"']http://"
}

# Print writes to a fixed name in /tmp, where another user can put a link first.
find_fixed_temp_files() {
  scan_scripts "$1" ">[[:space:]]*[\"']?/tmp/[^\$]"
}

# Lines that evaluate a variable, and why that is safe.
readonly -a REVIEWED_EVALS=(
  # Assignments that switch-theme.sh prints from the theme files of this repo
  'src/zsh/aliases.zsh:eval "$settings"'
)

# Print code that runs the value of a variable as a command. eval "$(tool init)" is not
# reported: that is how tools set up a shell.
find_evaluated_variables() {
  local hits line file text
  hits="$(scan_scripts "$1" \
    '[^[:alnum:]_]eval[[:space:]]+"?(`|\$[A-Za-z0-9_{@*])' \
    '[^[:alnum:]_](ba|z)?sh[[:space:]]+-[a-z]*c[[:space:]]+"?\$[A-Za-z0-9_{@*]')" || return
  for line in "${(@f)hits}"; do
    file="${line%%:*}"
    text="${line#*:*:}"
    text="${text#"${text%%[^[:space:]]*}"}"
    (( ${REVIEWED_EVALS[(Ie)$file:$text]} )) || print -r -- "$line"
  done
}

# ============================================================================
# HELPERS
# ============================================================================

# Fail when a scan finds something in this checkout, or cannot run.
# Usage: assert_clean <scan> <message>
assert_clean() {
  local found
  if [[ ! -e "$DOTFILES_DIR/.git" ]]; then
    skip "not a git checkout"
    return
  fi
  found="$("$1" "$DOTFILES_DIR")" || { fail "$1 could not run: $found"; return; }
  assert_empty "$found" "$2"
}

# Make a repository with a harmless script and one more file, not committed. Sets REPO.
# Usage: new_repo <path> <content>
new_repo() {
  REPO="$TEST_TMP_DIR/repo"
  rm -rf "$REPO"
  mkdir -p "$REPO/src" "$REPO/${1:h}"
  git -C "$REPO" init -q --template=
  print -r -- 'echo "harmless"' >"$REPO/src/harmless.sh"
  print -r -- "$2" >"$REPO/$1"
}

# Usage: assert_reports <scan> <path> <content>
assert_reports() {
  local found
  new_repo "$2" "$3"
  found="$("$1" "$REPO")" || fail "$1 could not run"
  assert_contains "$found" "$2" "$1 should report $2: $3"
}

# Usage: assert_accepts <scan> <path> <content>
assert_accepts() {
  local found
  new_repo "$2" "$3"
  found="$("$1" "$REPO")" || fail "$1 could not run"
  assert_empty "$found" "$1 should accept $2: $3"
}

# ============================================================================
# TESTS
# ============================================================================

test_no_private_keys() {
  assert_clean find_private_keys "Private key in the repository"
}

test_private_keys_are_found() {
  # Put together at run time, so that no scanner finds a key in this file
  local dashes="-----" body="${(l:64::Ab1/:)}" kind
  for kind in "" "RSA " "EC " "OPENSSH " "ENCRYPTED "; do
    assert_reports find_private_keys config/id_key "${dashes}BEGIN ${kind}PRIVATE KEY$dashes
$body"
  done
  assert_reports find_private_keys key.asc "${dashes}BEGIN PGP PRIVATE KEY BLOCK$dashes"
  assert_reports find_private_keys account.json \
    "{\"private_key\": \"${dashes}BEGIN PRIVATE KEY$dashes\\n$body\\n\"}"

  assert_accepts find_private_keys redact.sh "sed 's/${dashes}BEGIN RSA PRIVATE KEY$dashes.*//'"
  assert_accepts find_private_keys id_key.pub "${dashes}BEGIN PUBLIC KEY$dashes
$body"
}

test_no_hardcoded_secrets() {
  command -v gitleaks >/dev/null || { skip "gitleaks is not installed"; return; }
  assert_clean find_secrets "Secret in src. Mark a false one with a gitleaks:allow comment"
}

test_hardcoded_secrets_are_found() {
  command -v gitleaks >/dev/null || { skip "gitleaks is not installed"; return; }
  # Put together at run time, so that no scanner finds a secret in this file
  local aws="AKIA""QYLPMN5HFIQR7BBB"
  assert_reports find_secrets src/scripts/deploy "aws_access_key_id = \"$aws\""
  assert_accepts find_secrets src/ai.lua 'api_key = "ANTHROPIC_API_KEY"'
}

test_no_insecure_downloads() {
  assert_clean find_insecure_downloads "Download that can be tampered with"
}

test_insecure_downloads_are_found() {
  local code
  local -a insecure=(
    'curl -k https://example.com'
    'curl -fsSLk https://example.com'
    'curl https://example.com -sk'
    'curl --silent --insecure https://example.com'
    $'curl -fsSL \\\n  --insecure \\\n  https://example.com'
    'curl http://example.com/install.sh | sh'
    'curl -fsSL "http://example.com/install.sh"'
    'wget -q --no-check-certificate https://example.com'
    'wget -qO- http://example.com'
  )
  for code in "${insecure[@]}"; do
    assert_reports find_insecure_downloads src/scripts/fetch $'#!/usr/bin/env zsh\n'"$code"
  done
  assert_reports find_insecure_downloads src/setup/get.sh "$insecure[1]"
  assert_reports find_insecure_downloads src/zsh/zshrc "$insecure[1]"

  for code in \
    'curl -fsSL -o disk https://example.com' \
    'curl -fsSL https://example.com | tar -xk' \
    '# Never use curl -k https://example.com'; do
    assert_accepts find_insecure_downloads src/setup/get.sh "$code"
  done
  assert_accepts find_insecure_downloads src/notes "$insecure[1]"
}

test_no_fixed_temp_files() {
  assert_clean find_fixed_temp_files "Use mktemp for temporary files"
}

test_fixed_temp_files_are_found() {
  assert_reports find_fixed_temp_files src/scripts/log $'#!/bin/bash\necho x >/tmp/log'
  assert_reports find_fixed_temp_files src/setup/log.sh 'date >> "/tmp/log"'
  assert_accepts find_fixed_temp_files src/setup/log.sh 'date >"$(mktemp /tmp/log.XXXXXX)"'
}

test_no_evaluated_variables() {
  assert_clean find_evaluated_variables \
    "Runs the value of a variable. If that is safe, add the line to REVIEWED_EVALS with the reason"
}

test_evaluated_variables_are_found() {
  local code
  for code in 'eval "$1"' 'eval $command' 'eval "${command}"' 'eval `cat file`' \
    'bash -c "$command"' 'zsh -ic $command'; do
    assert_reports find_evaluated_variables src/scripts/run $'#!/usr/bin/env bash\n'"$code"
  done
  assert_reports find_evaluated_variables src/lib/run.zsh 'eval "$settings"'

  for code in 'eval "$(brew shellenv)"' 'bash -c '\''echo "$1"'\'' _ "$file"' \
    'retrieval "$1"' '  # eval "$1" would run it'; do
    assert_accepts find_evaluated_variables src/lib/run.zsh "$code"
  done
}

test_a_scan_that_cannot_run_is_a_failure() {
  local scan empty="$TEST_TMP_DIR/empty"
  mkdir -p "$empty"
  for scan in find_private_keys find_insecure_downloads find_fixed_temp_files \
    find_evaluated_variables; do
    # Without the ceiling, git would find a repository around the temp dir.
    GIT_CEILING_DIRECTORIES="$TEST_TMP_DIR:${TEST_TMP_DIR:A}" "$scan" "$empty" >/dev/null 2>&1
    assert_failure $? "$scan should notice that there is no repository"
  done
  command -v gitleaks >/dev/null || return 0
  find_secrets "$empty" >/dev/null 2>&1
  assert_failure $? "find_secrets should notice that there is no src"
}

test_file_permissions() {
  log "TRACE" "Checking file permissions"

  local issues=0

  # Check for world-writable files
  local world_writable=$(find "$DOTFILES_DIR" -type f -perm -002 2>/dev/null)
  if [[ -n "$world_writable" ]]; then
    log "ERROR" "World-writable files found:"
    echo "$world_writable" | while read -r file; do
      log "ERROR" "  - $file"
    done
    ((issues++))
  fi

  # Check for files with excessive permissions
  local excessive_perms=$(find "$DOTFILES_DIR" -type f -perm -077 \
    ! -path "*/\.git/*" \
    ! -name "*.sh" \
    ! -name "*.zsh" \
    2>/dev/null)

  if [[ -n "$excessive_perms" ]]; then
    log "WARNING" "Files with excessive permissions (group/other access):"
    echo "$excessive_perms" | head -5 | while read -r file; do
      log "WARNING" "  - $file"
    done
    ((issues++))
  fi

  [[ $issues -eq 0 ]] || return 1
  return 0
}

test_git_hooks_security() {
  log "TRACE" "Checking git hooks security"

  local hooks_dir="$DOTFILES_DIR/.git/hooks"

  if [[ -d "$hooks_dir" ]]; then
    for hook in "$hooks_dir"/*; do
      [[ -f "$hook" ]] || continue
      [[ "$hook" == *.sample ]] && continue

      # Check if hook is executable
      if [[ -x "$hook" ]]; then
        log "INFO" "Active git hook found: $(basename "$hook")"

        # Check for dangerous patterns in hooks. Word-bound the short
        # tokens: a bare "format" used to match "inFORMATion" in an echo.
        if grep -qE "(rm -rf|dd if=|\bmkfs\b|\bshred\b)" "$hook" 2>/dev/null; then
          log "ERROR" "Dangerous command in git hook: $(basename "$hook")"
          return 1
        fi
      fi
    done
  fi

  return 0
}

test_dependency_vulnerabilities() {
  log "TRACE" "Checking for known vulnerabilities in dependencies"

  # Check npm packages if package.json exists
  if [[ -f "$DOTFILES_DIR/package.json" ]]; then
    if command -v npm >/dev/null 2>&1; then
      local audit_output=$(cd "$DOTFILES_DIR" && npm audit --json 2>/dev/null)
      local vulnerabilities=$(echo "$audit_output" | jq '.metadata.vulnerabilities.total' 2>/dev/null)

      if [[ -n "$vulnerabilities" ]] && [[ "$vulnerabilities" -gt 0 ]]; then
        log "WARNING" "npm audit found $vulnerabilities vulnerabilities"

        local critical=$(echo "$audit_output" | jq '.metadata.vulnerabilities.critical' 2>/dev/null)
        if [[ -n "$critical" ]] && [[ "$critical" -gt 0 ]]; then
          log "ERROR" "Critical vulnerabilities found: $critical"
          return 1
        fi
      fi
    fi
  fi

  # Check for outdated tools with known vulnerabilities
  local tools_to_check=(
    "openssl:1.0" # Old OpenSSL versions
    "bash:3."     # Shellshock vulnerable versions
  )

  for tool_pattern in "${tools_to_check[@]}"; do
    local tool="${tool_pattern%:*}"
    local bad_version="${tool_pattern#*:}"

    if command -v "$tool" >/dev/null 2>&1; then
      local version=$("$tool" --version 2>&1 | head -1)
      if [[ "$version" == *"$bad_version"* ]]; then
        log "WARNING" "Outdated $tool version may have vulnerabilities: $version"
      fi
    fi
  done

  return 0
}

run_test_functions
run_tests
