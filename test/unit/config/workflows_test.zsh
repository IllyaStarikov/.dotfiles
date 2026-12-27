#!/usr/bin/env zsh
# Unit tests for .github/workflows/*.yml
#
# Validates that every workflow:
#   1. Is parseable as YAML, and has a name, triggers and jobs
#   2. Pins every action to a commit of a version that the runners still support
#   3. Declares its permissions, and gives no job all of them
#   4. Has a time limit for every job
#   5. References paths and files that actually exist
#   6. Reads every variable that it writes to GITHUB_ENV
#
# Also validates the workflows' README and dependabot.yml. The scripts inside the workflows are
# run by workflow_{lint,release,steps,test}_test.zsh.

TEST_DIR="$(cd "$(dirname "$(dirname "$(dirname "$0")")")" && pwd)"
DOTFILES_DIR="$(dirname "$TEST_DIR")"

export TEST_TMP_DIR="${TEST_TMP_DIR:-/tmp/dotfiles_test_$$}"
mkdir -p "$TEST_TMP_DIR"

source "${TEST_DIR}/lib/test_helpers.zsh"
source "${TEST_DIR}/lib/workflow_sandbox.zsh"

readonly WORKFLOWS_DIR="${DOTFILES_DIR}/.github/workflows"

# ============================================================================
# Discovery
# ============================================================================

test_workflows_directory_exists() {
  test_case ".github/workflows directory exists"
  if [[ -d "$WORKFLOWS_DIR" ]]; then
    pass
  else
    fail "workflows directory not found: $WORKFLOWS_DIR"
  fi
}

test_workflows_directory_not_empty() {
  test_case "workflows directory contains YAML files"
  local count
  count=$(find "$WORKFLOWS_DIR" -name "*.yml" -o -name "*.yaml" 2>/dev/null | wc -l | tr -d ' ')
  if [[ "$count" -gt 0 ]]; then
    pass
  else
    fail "no workflow YAML files found"
  fi
}

# ============================================================================
# Policies
# ============================================================================

# Fail unless a jq program prints nothing for every workflow. Usage: expect_none <message> <program>
expect_none() {
  local file json found
  local -a offenders
  for file in "$WORKFLOWS_DIR"/*.yml(:t); do
    json="$(github_json "workflows/$file")"
    # Without input jq prints nothing and succeeds, whatever the program is.
    if [[ ! -s "$json" ]]; then
      offenders+=("$file (not readable as YAML)")
    elif ! found="$(jq -r "$2" "$json" 2>&1)" || [[ -n "$found" ]]; then
      offenders+=("$file (${found//$'\n'/, })")
    fi
  done
  assert_empty "${(j:; :)offenders}" "$1"
}

test_all_workflows_have_required_keys() {
  test_case "Every workflow parses and has a name, triggers and jobs"
  # YAML reads the key `on` as true.
  expect_none "missing" '(if has("true") then .on = .["true"] else . end) as $workflow
    | "name", "on", "jobs" | select($workflow[.] | not)' && pass
}

# The comment is what Dependabot updates, and what tells a reader which version a commit is.
test_actions_are_pinned_to_a_supported_version() {
  test_case "Every action is pinned to a commit, with its version in a comment"
  # The first major version that runs on Node 24. The runners have nothing older.
  local -A oldest=(
    # keep-sorted start
    actions/cache 5
    actions/checkout 5
    actions/github-script 8
    actions/setup-python 6
    actions/upload-artifact 6
    docker/build-push-action 7
    docker/setup-buildx-action 4
    peter-evans/create-pull-request 8
    softprops/action-gh-release 3
    # keep-sorted end
  )
  local file line action count=0
  local -a offenders
  for file in "$WORKFLOWS_DIR"/*.yml "$GITHUB_DIR"/actions/*/action.yml; do
    while IFS= read -r line; do
      action="${line#*uses: }"
      [[ "$action" == ./* ]] && continue
      ((count++))
      if [[ ! "$action" =~ '^([^@]+)@[0-9a-f]{40} # v([0-9]+)\.[0-9]+\.[0-9]+$' ]]; then
        offenders+=("${file#$GITHUB_DIR/}: $action (not pinned)")
      elif (( match[2] < ${oldest[$match[1]]:-0} )); then
        offenders+=("${file#$GITHUB_DIR/}: $action (too old)")
      fi
    done < <(grep -E '^[^#]*uses:' "$file")
  done
  assert_greater_than "$count" 20 "actions" && assert_empty "${(F)offenders}" && pass
}

# Without a block at the top, a job gets whatever the settings of the repository allow.
test_permissions_are_declared_and_limited() {
  test_case "Every workflow declares its permissions, and no job has all of them"
  expect_none "permissions" '(select(.permissions == null) | "none declared"),
    ({ workflow: . } + .jobs | to_entries[] | select(.value.permissions == "write-all")
      | "write-all for the \(.key)")' && pass
}

# GitHub stops a job that hangs only after six hours.
test_every_job_has_a_time_limit() {
  test_case "Every job has a time limit"
  expect_none "without timeout-minutes" \
    '.jobs | to_entries[] | select(.value["timeout-minutes"] == null) | .key' && pass
}

# ============================================================================
# Path references
# ============================================================================

# A workflow that refers to src/<foo> should not point at a path that
# does not exist in the repo. This catches stale paths after refactoring.
# We only check src/, not test/ or config/, because those frequently
# refer to runtime paths under $HOME (e.g. ~/.config/nvim, test/logs/)
# rather than repo files.
test_workflow_paths_resolve() {
  test_case "Workflow src/ path references resolve"
  local failed=()
  local file refs
  setopt local_options null_glob
  for file in "$WORKFLOWS_DIR"/*.yml "$WORKFLOWS_DIR"/*.yaml; do
    [[ -f "$file" ]] || continue
    # Extract src/... references that look like real file paths
    # (must start with `src/` followed by a non-empty path component).
    refs=$(grep -oE "\bsrc/[a-zA-Z0-9_/-][a-zA-Z0-9_./-]*" "$file" 2>/dev/null \
      | sort -u)
    while IFS= read -r ref; do
      [[ -z "$ref" ]] && continue
      # Strip trailing punctuation that might have been captured.
      ref="${ref%[\`,\'\"]}"
      # Strip trailing slash so we can check both file and dir.
      ref="${ref%/}"
      if [[ ! -e "$DOTFILES_DIR/$ref" ]]; then
        failed+=("$(basename "$file"): $ref")
      fi
    done <<<"$refs"
  done

  if (( ${#failed[@]} == 0 )); then
    pass
  else
    fail "Broken workflow path refs: ${failed[*]}"
  fi
}

# ============================================================================
# Variables, documentation, Dependabot
# ============================================================================

# A flag that nothing reads is a decision that nothing acts on.
test_github_env_variables_are_read() {
  test_case "Every variable written to GITHUB_ENV is read in the same workflow"
  local -aU unread
  local file line name
  for file in "$WORKFLOWS_DIR"/*.yml; do
    while IFS= read -r line; do
      [[ "$line" =~ '([A-Za-z_][A-Za-z0-9_]*)=.*>> *"?\$GITHUB_ENV' ]] || continue
      name="$match[1]"
      grep -v 'GITHUB_ENV' "$file" | grep -qE "(\\$\{?|env\.)$name([^A-Za-z0-9_]|\$)" \
        || unread+=("$(basename "$file"): $name")
    done <"$file"
  done
  if (( ${#unread} == 0 )); then
    pass
  else
    fail "Never read: ${(j:, :)unread}"
  fi
}

test_readme_lists_the_workflows() {
  test_case "The README lists exactly the workflows that exist"
  local -a listed on_disk
  listed=("${(@f)$(sed -nE 's/^- `([a-z0-9-]+\.yml)`.*/\1/p' "$WORKFLOWS_DIR/README.md" | sort)}")
  # The tests read *.yml only, so a *.yaml file has to be noticed here.
  on_disk=("$WORKFLOWS_DIR"/*.(yml|yaml)(:t))
  assert_equals "$listed" "$on_disk" && pass
}

# Dependabot reports a directory without a manifest only on its page on GitHub.
test_dependabot_directories_have_a_manifest() {
  test_case "Every directory in dependabot.yml has a manifest of its ecosystem"
  local -a missing manifests
  local key value ecosystem="" checked=0 directory
  while read -r key value; do
    value="${value//[\'\"]/}"
    case "$key" in
      -) [[ "$value" == "package-ecosystem: "* ]] && ecosystem="${value#*: }" ;;
      directory:)
        ((checked++))
        directory="$DOTFILES_DIR${value%/}"
        case "$ecosystem" in
          github-actions) manifests=("$directory"/.github/workflows/*.yml(N)) ;;
          gitsubmodule) manifests=("$directory"/.gitmodules(N)) ;;
          docker) manifests=("$directory"/*[Dd]ockerfile*(N)) ;;
          pip)
            manifests=("$directory"/(setup.py|setup.cfg|Pipfile|*requirements*.(txt|in))(N))
            # A pyproject.toml can hold nothing but the settings of tools.
            [[ -f "$directory/pyproject.toml" ]] \
              && grep -qE '^\[(project|build-system|tool\.poetry)' "$directory/pyproject.toml" \
              && manifests+=("$directory/pyproject.toml")
            ;;
          *) manifests=() ;; # Add the ecosystem here.
        esac
        (( ${#manifests} )) || missing+=("$ecosystem $value")
        ;;
    esac
  done <"$DOTFILES_DIR/.github/dependabot.yml"

  if (( checked == 0 )); then
    fail "no directory found in dependabot.yml"
  elif (( ${#missing} )); then
    fail "No manifest for: ${(j:, :)missing}"
  else
    pass
  fi
}

# Knows the inputs of the actions, the contexts and the runner labels, which YAML does not.
test_actionlint_accepts_the_workflows() {
  test_case "actionlint accepts the workflows"
  if ! command -v actionlint >/dev/null 2>&1; then
    skip "actionlint is not installed"
    return
  fi
  local output
  # Without shellcheck and pyflakes: their versions, and so their findings, differ.
  if output="$(actionlint -no-color -shellcheck= -pyflakes= "$WORKFLOWS_DIR"/*.yml 2>&1)"; then
    pass
  else
    fail "$output"
  fi
}

# ============================================================================
# Run tests
# ============================================================================

test_suite "GitHub workflows" \
  test_workflows_directory_exists \
  test_workflows_directory_not_empty \
  test_all_workflows_have_required_keys \
  test_actions_are_pinned_to_a_supported_version \
  test_permissions_are_declared_and_limited \
  test_every_job_has_a_time_limit \
  test_workflow_paths_resolve \
  test_github_env_variables_are_read \
  test_readme_lists_the_workflows \
  test_dependabot_directories_have_a_manifest \
  test_actionlint_accepts_the_workflows
run_tests
