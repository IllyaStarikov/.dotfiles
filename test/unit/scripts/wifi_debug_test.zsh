#!/usr/bin/env zsh
# Unit tests for src/scripts/wifi-debug and its completion.
# The logic checks live in wifi_debug_checks.py (synthetic data and 127.0.0.1 only).

source "$(dirname "$0")/../../lib/test_helpers.zsh"

SCRIPT="${DOTFILES_DIR}/src/scripts/wifi-debug"
COMPLETION="${DOTFILES_DIR}/src/zsh/completions/_wifi-debug"
CHECKS="${DOTFILES_DIR}/test/unit/scripts/wifi_debug_checks.py"

describe "wifi-debug"

test_case "wifi-debug: is executable and runs with python3"
if [[ -x "$SCRIPT" && "$(head -n1 "$SCRIPT")" == "#!/usr/bin/env python3" ]]; then
  pass
else
  fail "missing, not executable, or wrong first line: $SCRIPT"
fi

if ! command -v python3 >/dev/null 2>&1; then
  skip "python3 not installed"
  return 0 2>/dev/null || exit 0
fi

# Found before HOME moves, because a pyenv shim looks for its settings there.
PYTHON="$(python3 -c 'import sys; print(sys.executable)')"
export HOME="${TEST_TMP_DIR}/wifi-debug-home"
export XDG_STATE_HOME="${HOME}/.local/state"
mkdir -p "$HOME"

test_case "wifi-debug: --help explains usage, output and what leaves the house"
help_out="$("$PYTHON" "$SCRIPT" --help 2>&1)"
if [[ "$help_out" == *"USAGE:"* && "$help_out" == *"summary.md"* \
  && "$help_out" == *"never uploaded"* && "$help_out" == *"--lan-only"* ]]; then
  pass
else
  fail "help is missing expected sections"
fi

test_case "wifi-debug: rejects unknown options with exit code 2"
"$PYTHON" "$SCRIPT" --nope >/dev/null 2>&1
rc=$?
if [[ $rc -eq 2 ]]; then
  pass
else
  fail "expected exit 2, got $rc"
fi

test_case "wifi-debug: logic checks pass"
checks_out="$("$PYTHON" "$CHECKS" 2>&1)"
if [[ $? -eq 0 ]]; then
  pass
else
  fail "$checks_out"
fi

test_case "_wifi-debug completion: valid and offers every option in --help"
missing=()
for option in $(print -r -- "$help_out" | grep -oE '^  --[a-z-]+' | sort -u); do
  grep -q -- "$option" "$COMPLETION" 2>/dev/null || missing+=("$option")
done
if [[ "$(head -n1 "$COMPLETION" 2>/dev/null)" == "#compdef wifi-debug" && ${#missing} -eq 0 ]] \
  && zsh -n "$COMPLETION"; then
  pass
else
  fail "completion missing, invalid, or lacks: ${missing[*]}"
fi

test_case "wifi-debug: the checks left nothing in the home folder"
if [[ -z "$(ls -A "$HOME")" ]]; then
  pass
else
  fail "found: $(ls -A "$HOME")"
fi

(( FAILED == 0 ))
