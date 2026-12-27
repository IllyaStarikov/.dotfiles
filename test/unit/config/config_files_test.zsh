#!/usr/bin/env zsh
# The JSON files in config/: something reads each of them, the settings in them have an
# effect, and config/README.md describes them as they are.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:A:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"

source "$TEST_DIR/lib/test_helpers.zsh"

CONFIG="$DOTFILES_DIR/config"
README="$CONFIG/README.md"
WORK="$(mktemp -d "$TEST_TMP_DIR/config_files.XXXXXX")"
export HOME="$WORK/home"
export XDG_CONFIG_HOME="$HOME/.config"
export ZDOTDIR="$HOME"
mkdir -p "$HOME"

# These two still name a schema that is not in the repository.
readonly KNOWN_MISSING_SCHEMAS=(packages.json urls.json)

command -v jq >/dev/null || skip_file "jq is not installed"

# The code under src/ without comment lines, where the readers of the files are.
READERS="$(grep -rhIv -E '^[[:space:]]*(#|--|//)' "$DOTFILES_DIR/src" \
  --exclude='*.md' --exclude-dir=.ruff_cache --exclude-dir=cortex)"

# Print the path of every setting in a JSON file, as .section.key. Keys that start with
# "_" or "$" are remarks.
settings_in() {
  jq -r 'paths(type != "object" and type != "array") | select(all(.[]; type == "string"))
    | select(any(.[]; test("^[_$]")) | not) | "." + join(".")' "$1"
}

# Print the queries that the code makes in a JSON file through src/lib/config.zsh.
queries_of() {
  local reader='(get_config|load_config_array|get_config_array)( [a-z_]+)?'
  print -r -- "$READERS" \
    | sed -nE "s/.*$reader \"?$1\"? \"?(\\.[^\" )]+).*/\\3/p"
}

test_every_file_is_read_by_something() {
  local file
  for file in "$CONFIG"/*.json; do
    assert_contains "$READERS" "${file:t}" "nothing under src/ reads config/${file:t}"
  done
}

test_every_timeout_is_read() {
  local setting
  local -a settings=("${(@f)$(settings_in "$CONFIG/timeouts.json")}")
  local -a queries=("${(@f)$(queries_of timeouts.json)}")
  assert_greater_than "${#settings[@]}" 3
  for setting in "${settings[@]}"; do
    (( ${queries[(Ie)$setting]} )) || fail "nothing reads $setting in timeouts.json"
  done
}

# A query for a setting that is gone silently returns the default of its caller.
test_every_query_finds_a_setting() {
  local file query
  local -i count=0
  for file in timeouts.json urls.json packages.json; do
    for query in "${(@fu)$(queries_of "$file")}"; do
      [[ "$query" == *'$'* ]] && continue # completed at run time
      count+=1
      assert_not_equals "$(jq "$query" "$CONFIG/$file")" "null" "$query in $file"
    done
  done
  assert_greater_than "$count" 15 "the queries should be found"
}

# Without a standard that it needs, validate-configs stops and names it.
test_every_standard_is_checked() {
  local copy="$WORK/standards" setting output rc
  mkdir -p "$copy/config" "$copy/src/scripts"
  cp -R "$DOTFILES_DIR/src/lib" "$copy/src/"
  cp "$DOTFILES_DIR/src/scripts/validate-configs" "$copy/src/scripts/"
  local -a settings=("${(@f)$(settings_in "$CONFIG/standards.json")}")
  assert_greater_than "${#settings[@]}" 3
  for setting in "${settings[@]}"; do
    jq "del($setting)" "$CONFIG/standards.json" >"$copy/config/standards.json"
    output="$("$copy/src/scripts/validate-configs" 2>&1 </dev/null)"
    rc=$?
    assert_equals "$rc" 1 "without $setting"
    assert_contains "$output" "$setting is missing" "validate-configs ignores $setting"
  done
}

# An entry that matches nothing protects nothing, for example after a file was renamed.
test_every_ignored_path_of_fixy_exists() {
  local glob
  local -a found globs=("${(@f)$(jq -r '.ignore[]' "$CONFIG/fixy.json")}")
  assert_not_empty "$globs" "fixy.json should have an ignore list"
  for glob in "${globs[@]}"; do
    found=("$DOTFILES_DIR"/${~glob}(N))
    (( ${#found} )) || fail "no file matches $glob"
  done
}

test_schemas_exist() {
  local file schema
  for file in "$CONFIG"/*.json; do
    (( ${KNOWN_MISSING_SCHEMAS[(Ie)${file:t}]} )) && continue
    schema="$(jq -r '."$schema" // empty' "$file")"
    [[ -z "$schema" || "$schema" == *://* ]] && continue
    assert_file_exists "$CONFIG/$schema" "the \$schema of ${file:t}"
  done
}

# ── README.md ───────────────────────────────────────────────────────────────

test_readme_lists_the_files() {
  local -a listed=("${(@f)$(sed -nE 's/^\| `([^`]+)` .*/\1/p' "$README")}")
  local -a actual=("$CONFIG"/*.json(:t) cortex/config.yaml)
  assert_equals "${(j: :)${(@o)listed}}" "${(j: :)${(@o)actual}}"
}

test_readme_describes_the_sections_of_fixy_json() {
  local -a described=("${(@f)$(sed -nE 's/^- `([a-z_]+)`: .*/\1/p' "$README")}")
  assert_equals "${(j: :)${(@o)described}}" \
    "$(jq -r 'keys | join(" ")' "$CONFIG/fixy.json")"
}

test_readme_examples_are_entries_of_fixy_json() {
  local block
  local -i count=0
  for block in "${(@0)$(awk '/^```json/ { on = 1; next } /^```/ { if (on) printf "%c", 0; on = 0 }
    on' "$README")}"; do
    [[ -n "$block" ]] || continue
    count+=1
    print -r -- "$block" | jq -e --slurpfile actual "$CONFIG/fixy.json" \
      '. as $example | $actual[0] | contains($example)' >/dev/null \
      || fail "not in fixy.json: $block"
  done
  assert_greater_than "$count" 0 "the examples should be found"
}

test_readme_uses_options_that_fixy_has() {
  local help option
  help="$("$DOTFILES_DIR/src/scripts/fixy" --help 2>&1 </dev/null)"
  local -a options=("${(@fu)$(grep -E 'fixy .*--' "$README" | grep -oE -- '--[a-z-]+')}")
  assert_not_empty "$options" "the README should show an option"
  for option in "${options[@]}"; do
    assert_match "$help" "${option}[ ,]" "fixy --help does not list $option"
  done
}

run_test_functions
rm -rf "$WORK"
run_tests
