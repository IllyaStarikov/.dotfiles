#!/usr/bin/env zsh
# Smoke Tests - Code Quality Validation
# Ensures all source files pass linting and formatting checks

set -uo pipefail

source "$(dirname "$0")/../lib/test_helpers.zsh"

readonly DEBUG="${DEBUG:-0}"
# Outside the repo and without ~/.ruff.toml, ruff would use its own defaults.
readonly RUFF_CONFIG="$DOTFILES_DIR/src/language/ruff.toml"
readonly -a PYTHON_FILES=(
  "$DOTFILES_DIR/src/cortex"
  "$DOTFILES_DIR/src/scripts/wifi-debug"
  "$DOTFILES_DIR/test/unit/scripts/wifi_debug_checks.py"
)

echo -e "${BLUE}=== Smoke Tests - Code Quality Validation ===${NC}"

# All files that git does not ignore, but the samples that are broken on purpose. None outside a
# git checkout.
repo_files=()
if [[ -e "$DOTFILES_DIR/.git" ]]; then
  repo_files=("${(@0)$(git -C "$DOTFILES_DIR" ls-files -z --cached --others --exclude-standard \
    -- ':!test/fixtures')}")
  # Without the submodule, and without files that are deleted but not yet committed
  repo_files=("$DOTFILES_DIR"/${^repo_files}(N-.))
fi
lua_files=("${(@M)repo_files:#*.lua}")

# === Lua Syntax Validation ===
test_case "Lua files have valid syntax (luac -p)"
if ! command -v luac &>/dev/null; then
  skip "luac not installed"
elif (( ! ${#lua_files} )); then
  skip "git lists no Lua files"
else
  # luac stops at the first file with an error, so it gets one file at a time.
  syntax_errors=()
  for file in "${lua_files[@]}"; do
    output=$(luac -p "$file" 2>&1) || syntax_errors+=("$output")
  done

  if (( ! ${#syntax_errors} )); then
    pass "${#lua_files} Lua files validated"
  else
    fail "Syntax errors:"$'\n'"${(F)syntax_errors}"
  fi
fi

# === Lua Formatting ===
test_case "Lua files are properly formatted (stylua)"
if ! command -v stylua &>/dev/null; then
  skip "stylua not installed"
elif (( ! ${#lua_files} )); then
  skip "git lists no Lua files"
else
  if stylua --check --config-path "$DOTFILES_DIR/src/language/stylua.toml" "${lua_files[@]}"; then
    pass
  else
    fail "Lua files need formatting (run: src/scripts/fixy <file>)"
  fi
fi

# === Python Linting ===
test_case "Python files pass linting (ruff check)"
if ! command -v ruff &>/dev/null; then
  skip "ruff not installed"
else
  # Ruff knows our own modules by src/, which it looks for in the working directory.
  if ruff check --config "$RUFF_CONFIG" --config "src = ['$DOTFILES_DIR/src']" \
    "${PYTHON_FILES[@]}"; then
    pass
  else
    fail "Python linting errors (run: ruff check --fix <file>)"
  fi
fi

# === Python Formatting ===
test_case "Python files are properly formatted (ruff format)"
if ! command -v ruff &>/dev/null; then
  skip "ruff not installed"
else
  if ruff format --check --config "$RUFF_CONFIG" "${PYTHON_FILES[@]}"; then
    pass
  else
    fail "Python files need formatting (run: ruff format <file>)"
  fi
fi

# === Shell Syntax Validation ===
# The script finds the files with git. unit/config/shell_syntax_test.zsh tests it.
test_case "Shell scripts have valid syntax"
if [[ ! -e "$DOTFILES_DIR/.git" ]]; then
  skip "not a git checkout"
elif output=$(zsh "$DOTFILES_DIR/test/lib/check_shell_syntax.zsh" "$DOTFILES_DIR" 2>&1); then
  pass
else
  fail "$output"
fi

# === Shell Formatter ===
# fixy formats shell scripts with shfmt, which takes some valid zsh for a syntax error.
test_case "shfmt can read the shell scripts"
if ! shfmt -ln zsh </dev/null &>/dev/null; then
  skip "there is no shfmt that reads zsh"
elif (( ! ${#repo_files} )); then
  skip "git lists no files"
else
  # With -f it picks the shell scripts, by extension or #! line.
  shell_files=("${(@f)$(shfmt -f "${repo_files[@]}")}")
  if output=$(shfmt "${shell_files[@]}" 2>&1 >/dev/null); then
    pass
  else
    fail "$output"
  fi
fi

# === Hidden Exit Statuses ===
# After `local output=$(command)`, $? is the status of local: always 0. Print the lines with such
# an assignment whose next command reads $?, as "file:line". ShellCheck does not read zsh.
hidden_statuses() {
  find "$@" -type f ! -name "*.md" -exec env LC_ALL=C awk '
    FNR == 1 { hidden = "" }
    /^[[:space:]]*(#|$)/ { next }
    hidden != "" && /^[^;|&]*\$\?/ { print hidden }
    { hidden = "" }
    /^[[:space:]]*(local|typeset|declare|readonly|export)[[:space:]][^;]*="?\$\([^(].*\)"?$/ {
      hidden = FILENAME ":" FNR
    }
  ' {} +
}

test_case "No exit status is hidden by local"
if hidden=$(hidden_statuses "$DOTFILES_DIR/src" "$DOTFILES_DIR/test") && [[ -z "$hidden" ]]; then
  pass
else
  fail "Declare the variable first and assign to it on the next line:"$'\n'"$hidden"
fi

test_case "A hidden exit status is noticed"
sample="$TEST_TMP_DIR/hidden_statuses.zsh"
print -rl -- \
  'local output=$(false)' 'local status_code=$?' \
  '  readonly output="$(false)"' '' '  # A comment' '  if [[ $? -ne 0 ]]; then return 1; fi' \
  'local output; output=$(false)' 'status_code=$?' \
  'local sum=$((1 + 1))' 'status_code=$?' \
  'local output=$(true)' 'output=$(false) || status_code=$?' \
  'local output=$(true)' 'false' 'status_code=$?' >"$sample"
hidden=$(hidden_statuses "$sample")
assert_equals "$hidden" "$sample:1"$'\n'"$sample:3" && pass

# === JSON Validation ===
test_case "JSON files are valid (jq)"
if ! command -v jq &>/dev/null; then
  skip "jq not installed"
else
  errors=0
  json_files=($(find "$DOTFILES_DIR" -name "*.json" -type f -not -path "*/.git/*" -not -path "*/node_modules/*" 2>/dev/null))

  for file in "${json_files[@]}"; do
    if ! jq . "$file" >/dev/null 2>&1; then
      [[ "$DEBUG" == "1" ]] && echo "  Invalid JSON: $file"
      ((errors++))
    fi
  done

  if [[ $errors -eq 0 ]]; then
    pass "${#json_files[@]} JSON files validated"
  else
    fail "$errors JSON files are invalid"
  fi
fi

# === TOML Validation ===
# Limit to files we own. .dotfiles.private/, styleguide/ (third-party
# Google style submodule), and test/logs/ are out of scope for the
# audit and may contain TOML that we don't control.
test_case "TOML files are valid (taplo)"
if ! command -v taplo &>/dev/null; then
  skip "taplo not installed"
else
  errors=0
  toml_files=($(find "$DOTFILES_DIR" -name "*.toml" -type f \
    -not -path "*/.git/*" \
    -not -path "*/.dotfiles.private/*" \
    -not -path "*/styleguide/*" \
    -not -path "*/test/logs/*" \
    2>/dev/null))

  for file in "${toml_files[@]}"; do
    if ! taplo format --check "$file" 2>/dev/null; then
      [[ "$DEBUG" == "1" ]] && echo "  Invalid TOML: $file"
      ((errors++))
    fi
  done

  if [[ $errors -eq 0 ]]; then
    pass "${#toml_files[@]} TOML files validated"
  else
    fail "$errors TOML files need formatting"
  fi
fi

# === No Tabs in Lua/YAML/JSON ===
test_case "No tabs in space-indented files"
errors=0
files_with_tabs=$(grep -rl $'\t' "$DOTFILES_DIR/src" --include="*.lua" --include="*.yml" --include="*.yaml" --include="*.json" 2>/dev/null | head -10 || true)

if [[ -n "$files_with_tabs" ]]; then
  [[ "$DEBUG" == "1" ]] && echo "$files_with_tabs" | while read -r f; do echo "  Tabs found: $f"; done
  errors=$(echo "$files_with_tabs" | wc -l | tr -d ' ')
fi

if [[ $errors -eq 0 ]]; then
  pass
else
  fail "$errors files contain tabs (should use spaces)"
fi

# === No Trailing Whitespace ===
test_case "No trailing whitespace in source files"
errors=0
files_with_trailing=$(grep -rl '[[:space:]]$' "$DOTFILES_DIR/src" "$DOTFILES_DIR/test" \
  --include="*.sh" --include="*.zsh" --include="*.lua" --include="*.py" 2>/dev/null | head -10 || true)

if [[ -n "$files_with_trailing" ]]; then
  [[ "$DEBUG" == "1" ]] && echo "$files_with_trailing" | while read -r f; do echo "  Trailing whitespace: $f"; done
  errors=$(echo "$files_with_trailing" | wc -l | tr -d ' ')
fi

if [[ $errors -eq 0 ]]; then
  pass
else
  fail "$errors files have trailing whitespace"
fi

echo -e "\n${GREEN}=== Code Quality Summary ===${NC}"
echo "Passed: $PASSED, Failed: $FAILED, Skipped: $SKIPPED"

# Exit with error if any tests failed
[[ $FAILED -eq 0 ]] || exit 1
