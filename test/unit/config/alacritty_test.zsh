#!/usr/bin/env zsh
# Unit tests for src/alacritty.toml. Alacritty has no command that checks a config, so a TOML
# parser loads the file.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

# Run Python code that has `load`, the TOML parser. Python has one of its own since 3.11, and
# pip brings one along for older versions. Returns 77 when there is neither.
# Usage: with_toml <code> [argument]...
with_toml() {
  local code="$1"
  shift
  python3 -c "
import sys
try:
    from tomllib import load
except ImportError:
    try:
        from pip._vendor.tomli import load
    except ImportError:
        sys.exit(77)
$code" "$@"
}

if ! command -v python3 >/dev/null 2>&1 || ! with_toml ''; then
  skip "there is no Python with a TOML parser"
  exit 77
fi

# Print the problems found in a config file, one per line.
check_config() {
  with_toml '
from collections import Counter

try:
    with open(sys.argv[1], "rb") as file:
        config = load(file)
except ValueError as error:
    sys.exit(f"not valid TOML: {error}")

# Alacritty warns about a section it does not know, and then ignores it.
sections = {
    "general", "env", "window", "scrolling", "font", "colors", "bell", "selection",
    "cursor", "terminal", "mouse", "hints", "keyboard", "debug",
}
for name in config.keys() - sections:
    print("unknown section:", name)

bindings = config["keyboard"]["bindings"]
for binding in bindings:
    if "key" not in binding or len(binding.keys() & {"action", "chars", "command"}) != 1:
        print("needs a key and one thing to do:", binding)

# The modifiers and modes of a binding are sets, written in any order.
def trigger(binding):
    names = ("mods", "mode")
    parts = ["|".join(sorted(binding.get(name, "").split("|"))) for name in names]
    return " ".join([binding.get("key", ""), *parts]).strip()

for key, count in Counter(map(trigger, bindings)).items():
    if count > 1:
        print("bound twice:", key)

# A binding takes its key press away from the text, and replaces the built-in bindings of that
# key in the same mode.
for binding in bindings:
    modes = set(binding.get("mode", "").split("|"))
    key = binding.get("key", "")
    types_text = len(key) == 1 and set(binding.get("mods", "").split("|")) <= {"", "Shift"}
    if "Search" in modes and types_text:
        print("cannot be typed in a search:", trigger(binding))
    if "Search" in modes and key in ("Enter", "Return") and "~Vi" not in modes:
        print("stops Enter from confirming a search in vi mode:", trigger(binding))
    if "Vi" in modes and types_text:
        print("replaces a vi key:", trigger(binding))

# Alacritty picks a TERM that the machine has a terminfo entry for. macOS has none for
# "alacritty", so a fixed value leaves programs with an unknown terminal.
if "TERM" in config.get("env", {}):
    print("fixes TERM:", config["env"]["TERM"])
' "$1" 2>&1
}

test_config_has_no_problems() {
  assert_empty "$(check_config "$DOTFILES_DIR/src/alacritty.toml")"
}

test_check_finds_problems() {
  local config="$TEST_TMP_DIR/alacritty.toml"
  cat >"$config" <<'TOML'
[scroling]
history = 5

[[keyboard.bindings]]
key = "K"
mods = "Command|Shift"
action = "Quit"

[[keyboard.bindings]]
key = "K"
mods = "Shift|Command"
chars = "k"

[[keyboard.bindings]]
key = "K"

[[keyboard.bindings]]
key = "N"
mods = "Shift"
mode = "Search"
action = "SearchFocusPrevious"

[[keyboard.bindings]]
key = "Return"
mode = "Search"
action = "SearchFocusNext"

[[keyboard.bindings]]
key = "G"
mode = "Vi"
action = "ScrollToBottom"

[env]
TERM = "alacritty"
TOML
  assert_equals "$(check_config "$config")" "unknown section: scroling
needs a key and one thing to do: {'key': 'K'}
bound twice: K Command|Shift
cannot be typed in a search: N Shift Search
stops Enter from confirming a search in vi mode: Return  Search
replaces a vi key: G  Vi
fixes TERM: alacritty"

  print 'size = ' >"$config"
  assert_contains "$(check_config "$config")" "not valid TOML"
}

run_test_functions
run_tests
