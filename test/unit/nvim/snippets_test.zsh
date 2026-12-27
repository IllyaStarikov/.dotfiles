#!/usr/bin/env zsh
# Unit tests for src/neovim/snippets/*.lua
#
# Validates that every snippet file:
#   1. Parses cleanly with `luac -p` (no syntax errors)
#   2. Returns a list of snippets when Neovim loads it (skipped without LuaSnip)
#   3. Is formatted the way stylua does it
# snippet_expansion_test.zsh checks the text that the snippets insert.

TEST_DIR="$(cd "$(dirname "$(dirname "$(dirname "$0")")")" && pwd)"
DOTFILES_DIR="$(dirname "$TEST_DIR")"

export TEST_TMP_DIR="${TEST_TMP_DIR:-/tmp/dotfiles_test_$$}"
mkdir -p "$TEST_TMP_DIR"

source "${TEST_DIR}/lib/test_helpers.zsh"

readonly SNIPPETS_DIR="${DOTFILES_DIR}/src/neovim/snippets"

# ============================================================================
# Directory Layout
# ============================================================================

test_snippets_directory_exists() {
  test_case "src/neovim/snippets directory exists"
  if [[ -d "$SNIPPETS_DIR" ]]; then
    pass
  else
    fail "snippets directory not found: $SNIPPETS_DIR"
  fi
}

test_snippets_directory_not_empty() {
  test_case "snippets directory contains Lua files"
  local count
  count=$(find "$SNIPPETS_DIR" -name "*.lua" -type f 2>/dev/null | wc -l | tr -d ' ')
  if [[ "$count" -gt 0 ]]; then
    pass
  else
    fail "no .lua snippets found in $SNIPPETS_DIR"
  fi
}

# ============================================================================
# Per-file syntax validation
# ============================================================================

# Run `luac -p` on every snippet file. If any fails, list the offenders.
test_all_snippets_pass_luac() {
  test_case "Every snippet file passes luac -p"
  if ! command -v luac >/dev/null 2>&1; then
    skip "luac not installed"
    return
  fi

  local failed=()
  local file
  for file in "$SNIPPETS_DIR"/*.lua; do
    [[ -f "$file" ]] || continue
    if ! luac -p "$file" 2>/dev/null; then
      failed+=("$(basename "$file")")
    fi
  done

  if (( ${#failed[@]} == 0 )); then
    pass
  else
    fail "Snippets with syntax errors: ${failed[*]}"
  fi
}

# ============================================================================
# Per-file headless load
# ============================================================================

# Loads every file in one Neovim that has LuaSnip and nothing of the configuration.
test_all_snippets_load_headlessly() {
  test_case "Every snippet file returns a list of snippets"
  if ! command -v nvim >/dev/null 2>&1; then
    skip "nvim not installed"
    return
  fi

  # A test can have a private HOME, so look where the runner links the plugins and in the real
  # home as well.
  local data luasnip_dir=""
  for data in "${XDG_DATA_HOME:-$HOME/.local/share}" "${REAL_HOME:-$HOME}/.local/share"; do
    if [[ -d "$data/nvim/lazy/LuaSnip" ]]; then
      luasnip_dir="$data/nvim/lazy/LuaSnip"
      break
    fi
  done
  if [[ -z "$luasnip_dir" ]]; then
    skip "LuaSnip is not installed"
    return
  fi

  local output
  output="$(nvim --clean -i NONE -l - "$luasnip_dir" "$SNIPPETS_DIR" 2>&1 <<'LUA'
vim.opt.runtimepath:prepend(arg[1])
for _, file in ipairs(vim.fn.glob(arg[2] .. "/*.lua", true, true)) do
  local ok, result = pcall(dofile, file)
  local problem
  if not ok then
    problem = tostring(result)
  elseif type(result) ~= "table" or #result == 0 then
    problem = "returns no snippets"
  end
  if problem then
    print(("%s: %s"):format(vim.fs.basename(file), problem))
  end
end
print("done")
LUA
  )"
  assert_equals "$output" "done" && pass
}

# ============================================================================
# Style: stylua compliance
# ============================================================================

test_snippets_stylua_clean() {
  test_case "Every snippet file is stylua --check clean"
  if ! command -v stylua >/dev/null 2>&1; then
    skip "stylua not installed"
    return
  fi

  if stylua --check "$SNIPPETS_DIR" \
    --config-path "$DOTFILES_DIR/src/language/stylua.toml" 2>/dev/null; then
    pass
  else
    fail "Snippets need stylua formatting"
  fi
}

# ============================================================================
# Run tests
# ============================================================================

test_suite "Neovim snippets" \
  test_snippets_directory_exists \
  test_snippets_directory_not_empty \
  test_all_snippets_pass_luac \
  test_all_snippets_load_headlessly \
  test_snippets_stylua_clean
