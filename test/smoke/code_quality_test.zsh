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

# === Lua Syntax Validation ===
test_case "Lua files have valid syntax (luac -p)"
if ! command -v luac &>/dev/null; then
  skip "luac not installed"
else
  errors=0
  lua_files=($(find "$DOTFILES_DIR/src/neovim" "$DOTFILES_DIR/src/wezterm" -name "*.lua" 2>/dev/null))

  for file in "${lua_files[@]}"; do
    if ! luac -p "$file" 2>/dev/null; then
      [[ "$DEBUG" == "1" ]] && echo "  Syntax error: $file"
      ((errors++))
    fi
  done

  if [[ $errors -eq 0 ]]; then
    pass "${#lua_files[@]} Lua files validated"
  else
    fail "$errors Lua files have syntax errors"
  fi
fi

# === Lua Formatting ===
test_case "Lua files are properly formatted (stylua)"
if ! command -v stylua &>/dev/null; then
  skip "stylua not installed"
else
  if stylua --check "$DOTFILES_DIR/src/neovim" "$DOTFILES_DIR/src/wezterm" \
    --config-path "$DOTFILES_DIR/src/language/stylua.toml" 2>/dev/null; then
    pass
  else
    fail "Lua files need formatting (run: stylua src/neovim src/wezterm)"
  fi
fi

# === Python Linting ===
test_case "Python files pass linting (ruff check)"
if ! command -v ruff &>/dev/null; then
  skip "ruff not installed"
else
  if ruff check --config "$RUFF_CONFIG" "${PYTHON_FILES[@]}"; then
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

# === Zsh Syntax Validation ===
test_case "Zsh files have valid syntax (zsh -n)"
errors=0
zsh_files=($(find "$DOTFILES_DIR/src" "$DOTFILES_DIR/test" -name "*.zsh" 2>/dev/null))

for file in "${zsh_files[@]}"; do
  if ! zsh -n "$file" 2>/dev/null; then
    [[ "$DEBUG" == "1" ]] && echo "  Syntax error: $file"
    ((errors++))
  fi
done

# Also check zsh scripts without .zsh extension
zsh_scripts=($(grep -rl '^#!/usr/bin/env zsh' "$DOTFILES_DIR/src/scripts" 2>/dev/null || true))
for script in "${zsh_scripts[@]}"; do
  if ! zsh -n "$script" 2>/dev/null; then
    [[ "$DEBUG" == "1" ]] && echo "  Syntax error: $script"
    ((errors++))
  fi
done

total_zsh=$((${#zsh_files[@]} + ${#zsh_scripts[@]}))
if [[ $errors -eq 0 ]]; then
  pass "$total_zsh Zsh files validated"
else
  fail "$errors Zsh files have syntax errors"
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

# === Markdown Links ===
# Print the relative links in the Markdown files of a repository that lead to no file, as
# "file: link". Code is left out, because it holds examples. A link also counts as broken when
# git ignores the file or spells it differently: it would not work on GitHub.
broken_links() {
  local repo="${1:A}" files links line file link target
  local -A exists
  local -a markdown
  files="$(git -C "$repo" ls-files -z --cached --others --exclude-standard)" || return
  for file in "${(@0)files}"; do
    [[ -e "$repo/$file" ]] || continue
    [[ "$file" == *.md ]] && markdown+=("$file")
    while [[ "$file" != . ]]; do
      exists[$file]=1
      file="${file:h}"
    done
  done

  markdown=("${(@)markdown:#(styleguide|test/fixtures)/*}")
  links="$(cd "$repo" && LC_ALL=C awk '
    FNR == 1 { fence = "" }
    fence != "" { if ($1 ~ "^" fence) fence = ""; next }
    /^[[:space:]]*(```|~~~)/ { fence = substr($1, 1, 3); next }
    {
      gsub(/`[^`]*`/, "code")
      if ($0 ~ /^ *\[[^]^][^]]*]:/) print FILENAME "\t" $2
      while (match($0, /([]][(]|(href|src)=")[^)"[:space:]]+/)) {
        link = substr($0, RSTART, RLENGTH)
        $0 = substr($0, RSTART + RLENGTH)
        sub(/^([]][(]|[a-z]+=")/, "", link)
        print FILENAME "\t" link
      }
    }
  ' "${markdown[@]}")" || return

  for line in "${(@f)links}"; do
    file="${line%%$'\t'*}"
    link="${line#*$'\t'}"
    [[ -z "$link" || "$link" == (*:*|//*|\#*) ]] && continue
    target="${link%%[?#]*}"
    [[ "$target" == /* ]] || target="${file:h}/$target"
    target="$repo/${target//\%20/ }"
    target="${target:a}"
    [[ "$target" == "$repo" || -n "${exists[${target#$repo/}]:-}" ]] || print -r -- "$file: $link"
  done
}

test_case "Relative Markdown links lead to a file"
if [[ ! -e "$DOTFILES_DIR/.git" ]]; then
  skip "not a git checkout"
elif broken=$(broken_links "$DOTFILES_DIR") && [[ -z "$broken" ]]; then
  pass
else
  fail "Broken links:"$'\n'"$broken"
fi

test_case "Broken Markdown links are noticed"
links_repo="$TEST_TMP_DIR/links"
mkdir -p "$links_repo/doc/with space"
git -C "$links_repo" init -q --template=
print private.md >"$links_repo/.gitignore"
touch "$links_repo"/{README.md,doc/private.md,"doc/with space/a.md"}
# Deleted, and not yet committed
touch "$links_repo/doc/deleted.md"
git -C "$links_repo" add doc/deleted.md && rm "$links_repo/doc/deleted.md"
cat >"$links_repo/doc/README.md" <<'EOF'
[file](../README.md#top) [title](with%20space/a.md "Title") [`directory`](/doc/) [root](..)
[web](https://example.com/gone.md) [heading](#gone) `[code](gone.md)`
[reference]: ../README.md
[^1]: Footnote
```markdown
[code](gone.md)
```
[file](gone-file.md) and ![image](gone-image.png) <a href="gone-html.md">
[ignored](private.md) [other case](Readme.md)
[reference]: gone-reference.md
EOF
broken=$(broken_links "$links_repo")
expected=("doc/README.md: "{gone-file.md,gone-image.png,gone-html.md,private.md,Readme.md} \
  "doc/README.md: gone-reference.md")
if [[ "$broken" == "${(F)expected}" ]]; then
  pass
else
  fail "Expected:"$'\n'"${(F)expected}"$'\n'"Got:"$'\n'"$broken"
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
