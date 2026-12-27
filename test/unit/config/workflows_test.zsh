#!/usr/bin/env zsh
# Unit tests for .github/workflows/*.yml
#
# Validates that every workflow:
#   1. Is parseable as YAML
#   2. Has a `name`, `on`, and `jobs` top-level field
#   3. Uses up-to-date action versions where we can detect them
#   4. References paths and files that actually exist
#   5. Reads every variable that it writes to GITHUB_ENV
#
# Also validates the workflows' README and dependabot.yml. The scripts inside the workflows are
# run by workflow_{lint,release,steps,test}_test.zsh.

TEST_DIR="$(cd "$(dirname "$(dirname "$(dirname "$0")")")" && pwd)"
DOTFILES_DIR="$(dirname "$TEST_DIR")"

export TEST_TMP_DIR="${TEST_TMP_DIR:-/tmp/dotfiles_test_$$}"
mkdir -p "$TEST_TMP_DIR"

source "${TEST_DIR}/lib/test_helpers.zsh"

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
# Per-file YAML parse
# ============================================================================

test_all_workflows_parse_as_yaml() {
  test_case "Every workflow YAML parses cleanly"
  if ! command -v python3 >/dev/null 2>&1; then
    skip "python3 not installed"
    return
  fi

  # Verify PyYAML is available before running per-file checks.
  if ! python3 -c "import yaml" 2>/dev/null; then
    skip "PyYAML not installed"
    return
  fi

  local failed=()
  local file
  # Use null_glob so that missing extensions don't cause a no-match
  # error in zsh (the workflows dir only has .yml, not .yaml).
  setopt local_options null_glob
  for file in "$WORKFLOWS_DIR"/*.yml "$WORKFLOWS_DIR"/*.yaml; do
    [[ -f "$file" ]] || continue
    # Pass the filename via argv rather than string interpolation so
    # paths with spaces or special characters parse correctly.
    if ! python3 -c "
import sys, yaml
with open(sys.argv[1]) as f:
    yaml.safe_load(f)
" "$file" 2>/dev/null; then
      failed+=("$(basename "$file")")
    fi
  done

  if (( ${#failed[@]} == 0 )); then
    pass
  else
    fail "Workflows that failed YAML parse: ${failed[*]}"
  fi
}

# ============================================================================
# Required top-level fields
# ============================================================================

test_all_workflows_have_required_keys() {
  test_case "Every workflow has name, on, and jobs"
  local failed=()
  local file basename_no_ext
  # Use null_glob so that missing extensions don't cause a no-match
  # error in zsh (the workflows dir only has .yml, not .yaml).
  setopt local_options null_glob
  for file in "$WORKFLOWS_DIR"/*.yml "$WORKFLOWS_DIR"/*.yaml; do
    [[ -f "$file" ]] || continue
    basename_no_ext="$(basename "$file")"

    if ! grep -q "^name:" "$file" 2>/dev/null; then
      failed+=("$basename_no_ext (missing name)")
      continue
    fi
    if ! grep -q "^on:" "$file" 2>/dev/null; then
      failed+=("$basename_no_ext (missing on)")
      continue
    fi
    if ! grep -q "^jobs:" "$file" 2>/dev/null; then
      failed+=("$basename_no_ext (missing jobs)")
      continue
    fi
  done

  if (( ${#failed[@]} == 0 )); then
    pass
  else
    fail "${failed[*]}"
  fi
}

# ============================================================================
# Modern action versions
# ============================================================================

test_uses_modern_checkout_action() {
  test_case "All workflows use actions/checkout v4 or newer"
  local failed=()
  local file matches
  setopt local_options null_glob
  for file in "$WORKFLOWS_DIR"/*.yml "$WORKFLOWS_DIR"/*.yaml; do
    [[ -f "$file" ]] || continue
    matches=$(grep -E "uses:.*actions/checkout@v[0-3]([^0-9]|$)" "$file" 2>/dev/null)
    if [[ -n "$matches" ]]; then
      failed+=("$(basename "$file"): $matches")
    fi
  done

  if (( ${#failed[@]} == 0 )); then
    pass
  else
    fail "${failed[*]}"
  fi
}

test_uses_modern_cache_action() {
  test_case "All workflows use actions/cache v4 or newer"
  local failed=()
  local file matches
  setopt local_options null_glob
  for file in "$WORKFLOWS_DIR"/*.yml "$WORKFLOWS_DIR"/*.yaml; do
    [[ -f "$file" ]] || continue
    matches=$(grep -E "uses:.*actions/cache@v[0-3]([^0-9]|$)" "$file" 2>/dev/null)
    if [[ -n "$matches" ]]; then
      failed+=("$(basename "$file"): $matches")
    fi
  done

  if (( ${#failed[@]} == 0 )); then
    pass
  else
    fail "${failed[*]}"
  fi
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
  on_disk=("$WORKFLOWS_DIR"/*.yml(:t))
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
  test_all_workflows_parse_as_yaml \
  test_all_workflows_have_required_keys \
  test_uses_modern_checkout_action \
  test_uses_modern_cache_action \
  test_workflow_paths_resolve \
  test_github_env_variables_are_read \
  test_readme_lists_the_workflows \
  test_dependabot_directories_have_a_manifest \
  test_actionlint_accepts_the_workflows
run_tests
