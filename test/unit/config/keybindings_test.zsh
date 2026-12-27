#!/usr/bin/env zsh
# Behavioral tests for the key bindings of zsh and Neovim
#
# unit/nvim/keymaps_*_test.zsh checks what the Neovim mappings do and that the
# commands they run exist. zsh_startup_test.zsh covers Home, End and the like.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/zsh_sandbox.zsh"

# The Neovim runs below load the real config, which saves a session on exit. Keep
# sessions, shada and logs in the temp dir, away from the user's own.
export XDG_STATE_HOME="$TEST_TMP_DIR/state"

describe "Key Binding Behavioral Tests"

# nvim-based cases need the synced plugin stack: a plugin-less boot (fresh
# machine, CI - plugins are never installed there by design) emits lazy.nvim
# errors and aborts autocmd/command chains nondeterministically.
NVIM_RUNTIME_OK=0
nvim_plugins_synced && NVIM_RUNTIME_OK=1

# Print the value of a Lua expression in the configured Neovim. The marker keeps it
# apart from other messages.
nvim_value() {
  nvim --headless -c "lua io.stdout:write('\nVALUE=' .. tostring($1) .. '\n')" -c "qa!" 2>&1 \
    </dev/null | sed -n 's/^VALUE=//p'
}

test_case "Leader key is configured in Neovim"
if [[ $NVIM_RUNTIME_OK -eq 0 ]]; then
  skip "nvim plugins not synced (fresh/CI environment)"
else
  assert_equals "$(nvim_value 'vim.g.mapleader')" " " && pass
fi

test_case "Leader ff finds files in Neovim"
if [[ $NVIM_RUNTIME_OK -eq 0 ]]; then
  skip "nvim plugins not synced (fresh/CI environment)"
else
  assert_equals "$(nvim_value "vim.fn.maparg('<leader>ff', 'n') ~= '' and 'bound' or 'none'")" \
    bound && pass
fi

# One interactive zsh answers the cases below. Each line is "RESULT <name> <value>".
new_sandbox keys
sandbox_terminal_zsh -ic '
  print -r -- "RESULT main $(bindkey -lL main)"
  for entry in "viins ^X^E" "vicmd ^X^E" "vicmd v" "viins ^Q" "vicmd ^Q" "viins ^[." \
    "viins ^?" "viins ^R" "viins ^T" "viins ^[c" "viins ^S" "viins ^Xr"; do
    binding=(${=entry})
    print -r -- "RESULT $entry $(bindkey -M $binding[1] $binding[2])"
  done
  print -r -- "RESULT flowcontrol $options[flowcontrol]"
  print -r -- "RESULT select-widget $widgets[zle-keymap-select]"
  print -r -- "RESULT fzf ${+commands[fzf]}"
' >"$SANDBOX/keys"
readonly ZSH_KEYS="$(<"$SANDBOX/keys")"

test_case "Zsh uses vi mode"
assert_contains "$ZSH_KEYS" "RESULT main bindkey -A viins main" && pass

test_case "Zsh multiline editing bindings work"
() {
  local -a bindings=(
    'viins ^X^E "^X^E" edit-command-line'
    'vicmd ^X^E "^X^E" edit-command-line'
    'vicmd v "v" edit-command-line'
    'viins ^Q "^Q" push-line-or-edit'
    'vicmd ^Q "^Q" push-line-or-edit'
    'viins ^[. "^[." insert-last-word'
    'viins ^? "^?" backward-delete-char'
    'viins ^S "^S" history-incremental-search-forward'
    'viins ^Xr "^Xr" reset-completion'
  )
  local binding failed_before=$FAILED
  for binding in "${bindings[@]}"; do
    assert_contains "$ZSH_KEYS" "RESULT $binding"
  done
  # The terminal would keep Ctrl-S and Ctrl-Q for itself.
  assert_contains "$ZSH_KEYS" "RESULT flowcontrol off"
  (( FAILED == failed_before )) && pass
}

# Our widget must replace the one of Starship. Wrapping it recursed until zsh gave up.
test_case "Zsh changes the cursor shape with the vi mode"
assert_contains "$ZSH_KEYS" "RESULT select-widget user:_dotfiles-zle-keymap-select" && pass

test_case "fzf takes over Ctrl-R, Ctrl-T and ESC c in zsh"
if [[ "$ZSH_KEYS" == *"RESULT fzf 0"* ]]; then
  skip "fzf is not installed"
elif ! fzf --zsh &>/dev/null; then
  skip "this fzf has no --zsh option"
else
  assert_contains "$ZSH_KEYS" 'RESULT viins ^R "^R" fzf-history-widget' \
    && assert_contains "$ZSH_KEYS" 'RESULT viins ^T "^T" fzf-file-widget' \
    && assert_contains "$ZSH_KEYS" 'RESULT viins ^[c "^[c" fzf-cd-widget' && pass
fi

# Test: No keybinding prevents basic editing
test_case "Basic text editing remains functional"
if [[ $NVIM_RUNTIME_OK -eq 0 ]]; then
  skip "nvim plugins not synced (fresh/CI environment)"
else
  temp_file="$TEST_TMP_DIR/edit_test.txt"
  echo "test" >"$temp_file"

  # Without a "!", which would leave out the mappings
  output=$(nvim --headless "$temp_file" \
    -c "normal oNew Line" \
    -c "write" \
    -c "qa!" 2>&1)

  content=$(cat "$temp_file")
  rm -f "$temp_file"

  if [[ "$content" == *"New Line"* ]]; then
    pass "Text insertion works"
  else
    fail "Text insertion blocked"
  fi
fi

test_case "Escape returns to normal mode in Neovim"
if [[ $NVIM_RUNTIME_OK -eq 0 ]]; then
  skip "nvim plugins not synced (fresh/CI environment)"
else
  # The first key sequence shows that Neovim was in insert mode before.
  cat >"$TEST_TMP_DIR/escape.lua" <<'LUA'
local function mode_after(keys)
  _G.seen = nil
  local record = "<Cmd>lua _G.seen = vim.fn.mode()<CR>"
  local typed = vim.api.nvim_replace_termcodes(keys .. record, true, true, true)
  vim.api.nvim_feedkeys(typed, "mtx", false)
  return _G.seen
end
io.stdout:write(("\nMODE=%s %s\n"):format(mode_after("i"), mode_after("i<Esc>")))
LUA
  output="$(nvim --headless -c "luafile $TEST_TMP_DIR/escape.lua" -c "qa!" 2>&1 </dev/null)"
  assert_contains "$output" "MODE=i n" && pass
fi

# Test: Save and quit commands work
test_case "Save and quit commands remain functional"
if [[ $NVIM_RUNTIME_OK -eq 0 ]]; then
  skip "nvim plugins not synced (fresh/CI environment)"
else
  temp_file="$TEST_TMP_DIR/save_test.txt"
  echo "test content" >"$temp_file"

  nvim --headless "$temp_file" \
    -c "normal A modified" \
    -c "write" \
    -c "quit" 2>&1

  content=$(cat "$temp_file")
  rm -f "$temp_file"

  if [[ "$content" == *"modified"* ]]; then
    pass "Save command works"
  else
    fail "Save command failed"
  fi
fi

# Test: the runs above used the private state directory
test_case "Neovim keeps its state in the temp dir"
if [[ $NVIM_RUNTIME_OK -eq 0 ]]; then
  skip "nvim plugins not synced (fresh/CI environment)"
elif [[ -f "$TEST_TMP_DIR/state/nvim/shada/main.shada" ]]; then
  pass
else
  fail "no shada file in $TEST_TMP_DIR/state: Neovim wrote to another state directory"
fi

run_tests
