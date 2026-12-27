#!/usr/bin/env zsh
# Test: README.md at the top of the repository promises language servers and formatting only for
# languages that have them. This asks the configuration without plugins, see
# test/lib/nvim_sandbox.zsh, so it does not check that the programs are installed.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_sandbox.zsh"

# The language server and the file extension of each language that the page may name
typeset -A LANGUAGES=(
  Python "pyright py"
  JavaScript "ts_ls js"
  TypeScript "ts_ls ts"
  Go "gopls go"
  Rust "rust_analyzer rs"
  C/C++ "clangd cpp"
  Lua "lua_ls lua"
  Swift "sourcekit swift"
  LaTeX "texlab tex"
  Ruby "solargraph rb"
  Zig "zls zig"
)

command -v jq >/dev/null || skip_file "jq is not installed"
nvim_sandbox_init || exit $?
trap nvim_sandbox_cleanup EXIT

# The names of the servers that are on, one per line
nvim_sandbox_config <<'LUA' || exit 1
require("lsp").setup()
local names = vim.tbl_map(function(config)
  return config.name
end, vim.lsp.get_configs({ enabled = true }))
vim.fn.writefile(names, vim.env.NVIM_SANDBOX .. "/enabled")
LUA

names=("${(@f)$(sed -nE 's/^\*\*Languages:\*\* *(.*)/\1/p' "$DOTFILES_DIR/README.md" \
  | sed 's/ · /\n/g')}")

test_named_languages_have_a_server_and_a_formatter() {
  local name server extension
  assert_greater_than $#names 5 "the page should name languages" || return
  for name in $names; do
    if (( ! ${+LANGUAGES[$name]} )); then
      fail "$name has no language server, or this test does not know it"
      continue
    fi
    read -r server extension <<<"${LANGUAGES[$name]}"
    # Apple's server comes with Xcode.
    [[ "$server" == sourcekit && "$OSTYPE" != darwin* ]] \
      || grep -qx "$server" "$NVIM_SANDBOX/enabled" || fail "$name: $server is not on"
    jq -e --arg extension "$extension" '.extensions[$extension].formatters | length > 0' \
      "$DOTFILES_DIR/config/fixy.json" >/dev/null || fail "$name: fixy cannot format .$extension"
  done
}

test_there_are_as_many_languages_as_the_page_says() {
  local claim
  local -i count=0 servers
  # These two help with spelling and abbreviations, in languages that have a server of their own.
  servers="$(grep -cvxE 'emmet_ls|harper_ls' "$NVIM_SANDBOX/enabled")"
  grep -oE '[0-9]+\+? languages' "$DOTFILES_DIR/README.md" | while IFS= read -r claim; do
    count+=1
    (( ${claim%%[+ ]*} <= servers )) || fail "the page says $claim, and $servers servers are on"
  done
  assert_greater_than $count 0 "the page should say how many languages there are"
}

run_test_functions
run_tests
