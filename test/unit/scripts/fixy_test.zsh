#!/usr/bin/env zsh
# Behavioral tests for fixy, the universal formatter

source "${0:A:h:h:h}/lib/test_helpers.zsh"

describe "fixy formatter behavioral tests"

setup_test
FIXY="$DOTFILES_DIR/src/scripts/fixy"

# Formatters look for user settings, and pyenv shims for pyenv, under HOME.
export PYENV_ROOT="${PYENV_ROOT:-$HOME/.pyenv}"
export HOME="$TEST_TMP_DIR/home"
export XDG_CONFIG_HOME="$HOME/.config" XDG_CACHE_HOME="$HOME/.cache"
export XDG_STATE_HOME="$HOME/.local/state"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GOBIN GOPATH
mkdir -p "$HOME" "$TEST_TMP_DIR/python"

# fixy reads its config with python3 where jq is missing. A pyenv shim takes much
# longer to start than the interpreter behind it.
if (( $+commands[python3] )); then
  ln -s "$(python3 -c 'import sys; print(sys.executable)')" "$TEST_TMP_DIR/python/python3"
  path=("$TEST_TMP_DIR/python" $path)
fi

# Start a test in an empty directory. Its name holds "data" and "binary", which
# must not influence how a file is classified.
# Sets: DIR
fresh_dir() {
  DIR=$(mktemp -d "$TEST_TMP_DIR/data-binary.XXXXXX")
  DIR="${DIR:A}"
  cd "$DIR"
}

# Run fixy. Sets: OUT (stdout and stderr), ERR (stderr), RC
fixy() {
  RC=0
  OUT=$("$FIXY" "$@" 2>"$TEST_TMP_DIR/stderr" </dev/null) || RC=$?
  ERR=$(<"$TEST_TMP_DIR/stderr")
  OUT+=$'\n'"$ERR"
}

# Create a directory that holds only the commands fixy itself needs, and the
# named ones. As PATH it hides every other tool. Sets: BARE_PATH
make_bare_path() {
  BARE_PATH="$DIR/bare"
  mkdir -p "$BARE_PATH"
  local tool
  for tool in zsh perl git cat cmp expand head mktemp rm "$@"; do
    ln -s "$(whence -p $tool)" "$BARE_PATH/$tool"
  done
}

# Wait for a fixy in the background, and stop one that does not end.
# Usage: wait_for_fixy <pid>. Sets: RC
wait_for_fixy() {
  local pid="${1:?}" tries=0
  while kill -0 $pid 2>/dev/null && (( tries++ < 200 )); do sleep 0.1; done
  if kill -0 $pid 2>/dev/null; then
    pkill -P $pid
    kill $pid 2>/dev/null
    fail "fixy was still running after 20 seconds"
  fi
  RC=0
  wait $pid || RC=$?
}

# Compare a file with the exact expected bytes.
# Usage: assert_content <path> <expected, with printf escapes> [message]
assert_content() {
  local expected="$TEST_TMP_DIR/expected"
  printf "$2" >"$expected"
  cmp -s "$1" "$expected" \
    || fail "${3:-Unexpected content in ${1:t}}"$'\n'"$(diff "$expected" "$1" | command cat -vet)"
}

# Print a config in which one extension has one formatter.
# Usage: single_formatter_config <extension> <formatter> <command> <arguments>
single_formatter_config() {
  local config="$DIR/fixy-config.json"
  cat >"$config" <<EOF
{"formatters": {"$2": {"command": "$3", "format_args": "$4"}},
 "extensions": {"$1": {"language": "Test", "formatters": ["$2"]}}}
EOF
  print -r -- "$config"
}

# Print a config in which .sh files have the formatters "first" and "second",
# and "extra" as an additional one. Each is a command of the same name.
priority_config() {
  local config="$DIR/fixy-config.json"
  cat >"$config" <<'EOF'
{"formatters": {
   "first": {"command": "first", "format_args": "{file}"},
   "second": {"command": "second", "format_args": "{file}"},
   "extra": {"command": "extra", "format_args": "{file}"}},
 "extensions": {
   "sh": {"language": "Test", "formatters": ["first", "second"], "additional": ["extra"]}}}
EOF
  print -r -- "$config"
}

# Put a stand-in for a program into $DIR/bin.
# Usage: make_stub <name> <<<'<shell commands>'
make_stub() {
  mkdir -p "$DIR/bin"
  stand_in "$DIR/bin/$1"
}

# ---------------------------------------------------------------------------
# Formatting by language
# ---------------------------------------------------------------------------

UGLY_PY='def hello(  ):\n  print(  "world"  )\n'
CLEAN_PY='def hello():\n    print("world")\n'

test_python_is_formatted() {
  if ! (( $+commands[yapf] + $+commands[ruff] + $+commands[black] )); then
    skip "no Python formatter installed"
    return
  fi
  fresh_dir
  printf "$UGLY_PY" >a.py
  fixy a.py
  assert_success $RC "$OUT"
  assert_content a.py "$CLEAN_PY"
  fixy a.py
  assert_content a.py "$CLEAN_PY" "A second run changed a formatted file"
}

test_shell_is_formatted() {
  (( $+commands[shfmt] )) || { skip "shfmt not installed"; return }
  fresh_dir
  printf '#!/bin/bash\n  echo     "hello"\n    echo "world"\n' >a.sh
  fixy a.sh
  assert_success $RC "$OUT"
  assert_content a.sh '#!/bin/bash\necho "hello"\necho "world"\n'
}

test_lua_is_formatted_with_the_repo_style() {
  (( $+commands[stylua] )) || { skip "stylua not installed"; return }
  fresh_dir
  printf "if x then\n\tprint( 'a' )\nend\n" >a.lua
  fixy a.lua
  assert_success $RC "$OUT"
  assert_content a.lua 'if x then\n  print("a")\nend\n'
}

test_web_files_are_formatted() {
  (( $+commands[prettier] )) || { skip "prettier not installed"; return }
  fresh_dir
  printf 'function hello(){console.log("world")}\n' >a.js
  printf 'a:   1\nb:    [1,2]\n' >a.yaml
  printf '# T\n*  a\n*  b\n' >a.md
  printf '{"a":1,\n"b":[1,2]}\n' >a.json
  fixy a.js a.yaml a.md a.json
  assert_success $RC "$OUT"
  assert_content a.js "function hello() {\n  console.log('world');\n}\n"
  assert_content a.yaml 'a: 1\nb: [1, 2]\n'
  assert_content a.md '# T\n\n- a\n- b\n'
  assert_content a.json '{ "a": 1, "b": [1, 2] }\n'
}

# sqlformat comes with the Python package sqlparse. A pyenv shim for it can exist
# without the tool.
test_sql_is_formatted() {
  sqlformat --version >/dev/null 2>&1 || { skip "sqlformat not installed"; return }
  fresh_dir
  local clean='SELECT a,\n       b\nFROM t\nWHERE x=1;\n'
  printf 'select a,b from t where x=1;\n' >a.sql
  fixy a.sql
  assert_success $RC "$OUT"
  assert_not_contains "$OUT" "trying next"
  assert_content a.sql "$clean"
  fixy a.sql
  assert_content a.sql "$clean" "A second run changed a formatted file"
}

# TeX Live brings latexindent without the Perl modules that it needs. The name of the file
# matters: with "-o" latexindent takes a "++" at the end for a counter, and writes c0.tex.
test_latex_is_formatted() {
  # It exits with 2 after it has printed its version.
  [[ -n "$(latexindent --version 2>/dev/null)" ]] \
    || { skip "latexindent is missing or does not run"; return }
  fresh_dir
  printf '\\begin{itemize}\n\\item a\n\\end{itemize}\n' >c++.tex
  fixy c++.tex
  assert_success $RC "$OUT"
  assert_content c++.tex '\\begin{itemize}\n\t\\item a\n\\end{itemize}\n'
  assert_equals "$(print -rl -- *(D))" "c++.tex" "latexindent left files behind"
}

test_perl_is_formatted() {
  perltidy --version >/dev/null 2>&1 || { skip "perltidy not installed"; return }
  fresh_dir
  printf 'if($x){print   "a";}\n' >a.pl
  printf 'if($x){\n' >bad.pl
  fixy a.pl
  assert_success $RC "$OUT"
  assert_content a.pl 'if ($x) { print "a"; }\n'
  fixy bad.pl
  assert_failure $RC "$OUT"
  assert_contains "$ERR" "final indentation level: 1"
  assert_equals "$(print -rl -- *(D))" $'a.pl\nbad.pl' "perltidy left files behind"
}

# The stand-ins write the files that the real programs write with the same options.
test_backups_and_logs_of_formatters_are_not_left_behind() {
  fresh_dir
  make_stub latexindent <<EOF
file="\${!#}"
cruft="\${file%/*}"
for option; do
  case "\$option" in
    -c=*) cruft="\${option#-c=}" ;;
  esac
done
echo "\$cruft" >>"$TEST_TMP_DIR/cruft"
cp "\$file" "\$cruft/a.bak0" && echo log >"\$cruft/indent.log" && echo formatted >"\$file"
EOF
  make_stub perltidy <<'EOF'
cp "${!#}" "${!#}.bak"
echo formatted >"${!#}"
[[ " $* " != *" -bext=/ "* ]] || rm "${!#}.bak"
EOF
  mkdir docs
  echo original | tee docs/a.tex docs/b.tex >docs/a.pl
  : >"$TEST_TMP_DIR/cruft"
  local flag
  for flag in --formatters --parallel; do
    PATH="$DIR/bin:$PATH" fixy $flag docs/a.tex docs/b.tex docs/a.pl
    assert_success $RC "fixy $flag: $OUT"
  done
  assert_content docs/a.tex 'formatted\n'
  assert_content docs/a.pl 'formatted\n'
  assert_equals "$(print -rl -- docs/*(D:t))" $'a.pl\na.tex\nb.tex'

  local -a cruft=("${(@f)$(<"$TEST_TMP_DIR/cruft")}")
  assert_equals ${#cruft} 4
  assert_equals ${#${(u)cruft}} 4 "Two files shared a temporary directory"
  local dir
  for dir in "${cruft[@]}"; do
    [[ ! -e "$dir" ]] || fail "The temporary directory $dir still exists"
  done

  PATH="$DIR/bin:$PATH" fixy --dry-run --verbose docs/a.tex
  assert_contains "$OUT" "-c={tmpdir}" "A dry run needs no temporary directory"
}

# rufo exits with 3 when it changed the file, unless it is given --simple-exit.
test_ruby_file_that_rufo_changed_is_no_failure() {
  fresh_dir
  make_bare_path jq
  make_stub rufo <<'EOF'
echo formatted >"${!#}"
[[ " $* " == *" --simple-exit "* ]] || exit 3
EOF
  echo original >a.rb
  PATH="$DIR/bin:$BARE_PATH" fixy a.rb
  assert_success $RC "$OUT"
  assert_content a.rb 'formatted\n'
}

# prettier skips files that the .gitignore in the working directory matches,
# and reports success.
test_web_file_is_formatted_when_git_ignores_it() {
  (( $+commands[prettier] )) || { skip "prettier not installed"; return }
  fresh_dir
  mkdir ignored
  echo 'ignored/' >.gitignore
  printf 'a:   1\n' >ignored/a.yaml
  fixy ignored/a.yaml
  assert_content ignored/a.yaml 'a: 1\n'
}

test_syntax_error_is_not_reported_as_formatted() {
  (( $+commands[prettier] )) || { skip "prettier not installed"; return }
  fresh_dir
  echo 'function ( {' >a.js
  fixy -f a.js
  assert_failure $RC "$OUT"
  assert_content a.js 'function ( {\n'
  assert_not_contains "$OUT" "✓"
}

# With -c the config alone decides, even if a well-known formatter is installed.
test_only_configured_formatters_run() {
  fresh_dir
  make_stub prettier <<<"echo changed >'$DIR/a.js'"
  echo 'f( 1 )' >a.js
  PATH="$DIR/bin:$PATH" fixy -f -c "$(single_formatter_config js none no-such-tool '{file}')" a.js
  assert_success $RC "$OUT"
  assert_contains "$OUT" "Install one of: none"
  assert_content a.js 'f( 1 )\n'
}

test_cmakelists_is_formatted_as_cmake() {
  fresh_dir
  make_stub cmake-format <<<"printf '<%s>' \"\$@\" >'$DIR/args'"
  mkdir a.b
  echo 'project( x )' | tee a.b/CMakeLists.txt >notes.txt
  PATH="$DIR/bin:$PATH" fixy -f notes.txt
  [[ ! -e args ]] || fail "cmake-format ran on notes.txt"
  PATH="$DIR/bin:$PATH" fixy -f a.b/CMakeLists.txt
  assert_success $RC "$OUT"
  assert_equals "$(<args)" "<-i><$DIR/a.b/CMakeLists.txt>"
}

test_ruff_sorts_imports_but_keeps_unused_ones() {
  (( $+commands[ruff] )) || { skip "ruff not installed"; return }
  fresh_dir
  printf 'import sys\nimport os\n\nprint(  sys.argv )\n' >a.py
  fixy -f -c "$(single_formatter_config py ruff ruff 'format {file}')" a.py
  assert_content a.py 'import os\nimport sys\n\nprint(sys.argv)\n'
}

test_formatter_that_reads_stdin_does_not_block() {
  fresh_dir
  make_stub reads-stdin <<'EOF'
cat >/dev/null
echo formatted >"$1"
EOF
  echo original >a.sh
  local config="$(single_formatter_config sh stub reads-stdin '{file}')"

  # A pipe that stays open and never delivers anything, like Neovim's jobs.
  local hold
  mkfifo pipe
  exec {hold}<>pipe
  PATH="$DIR/bin:$PATH" "$FIXY" -f -c "$config" a.sh <&$hold >out 2>&1 &
  wait_for_fixy $!
  exec {hold}>&-
  assert_content a.sh 'formatted\n' "$(<out)"
}

# ---------------------------------------------------------------------------
# Failures
# ---------------------------------------------------------------------------

test_syntax_error_fails_with_the_formatters_message() {
  (( $+commands[shfmt] )) || { skip "shfmt not installed"; return }
  fresh_dir
  printf 'if true; then\n' >bad.sh
  printf 'x  \n' >good.txt
  local message="$(shfmt bad.sh 2>&1)" flag
  message="${message#*: }"
  for flag in --all --parallel; do
    fixy $flag bad.sh good.txt
    assert_failure $RC "fixy $flag: $OUT"
    assert_contains "$ERR" "$message" "fixy $flag"
    assert_contains "$OUT" "Failed: 1 files"
    assert_not_contains "$OUT" "FORMATTING COMPLETE"
    assert_content good.txt 'x\n' "fixy $flag stopped at the bad file"
  done
}

test_missing_file_fails_and_the_others_are_formatted() {
  local flag
  for flag in --all --parallel; do
    fresh_dir
    fixy $flag missing.txt
    assert_failure $RC "fixy $flag missing.txt"
    assert_contains "$ERR" "missing.txt"

    printf 'x  \n' >good.txt
    fixy $flag missing.txt good.txt
    assert_failure $RC "fixy $flag missing.txt good.txt"
    assert_contains "$OUT" "Processed: 1 files"
    assert_content good.txt 'x\n'
  done
}

test_unreadable_and_unwritable_files_fail() {
  (( EUID )) || { skip "root can read and write every file"; return }
  fresh_dir
  printf 'x  \n' | tee secret.txt >locked.txt
  chmod 000 secret.txt
  chmod 444 locked.txt
  fixy secret.txt
  assert_failure $RC "$OUT"
  assert_contains "$ERR" "secret.txt"
  local flag
  for flag in --trailing --formatters --all; do
    fixy $flag locked.txt
    assert_failure $RC "fixy $flag: $OUT"
  done
  printf 'clean\n' >clean.txt
  chmod 444 clean.txt
  fixy clean.txt
  assert_success $RC "A clean file needs no write: $OUT"
}

test_next_formatter_replaces_a_failing_one() {
  fresh_dir
  echo original >a.sh
  make_stub first <<<'echo first-is-broken >&2; exit 1'
  make_stub second <<<'echo formatted >"$1"'
  PATH="$DIR/bin:$PATH" fixy -f -c "$(priority_config)" a.sh
  assert_success $RC "$OUT"
  assert_content a.sh 'formatted\n'
  assert_equals "$ERR" "" "The error of a formatter that was replaced is noise"

  make_stub second <<<'echo second-is-broken >&2; exit 1'
  PATH="$DIR/bin:$PATH" fixy -f -c "$(priority_config)" a.sh
  assert_failure $RC "$OUT"
  assert_equals "$ERR" "first failed on $DIR/a.sh
first-is-broken
second failed on $DIR/a.sh
second-is-broken"
}

# Some releases of sqlformat open the file for writing, then find that they cannot
# parse it.
test_file_emptied_by_a_failing_formatter_is_restored() {
  fresh_dir
  local original='#!/bin/sh\necho "caf\xe9"  \n\n\n'
  make_stub first <<<': >"$1"; echo first-is-broken >&2; exit 1'
  printf "$original" >a.sh
  chmod 755 a.sh
  PATH="$DIR/bin:$PATH" fixy -f -c "$(priority_config)" a.sh
  assert_failure $RC "$OUT"
  assert_contains "$ERR" "first-is-broken"
  assert_content a.sh "$original"
  [[ -x a.sh ]] || fail "a.sh is no longer executable"

  make_stub second <<<'echo formatted >>"$1"'
  PATH="$DIR/bin:$PATH" fixy -f -c "$(priority_config)" a.sh
  assert_success $RC "$OUT"
  assert_content a.sh "${original}formatted\\n" "The next formatter got an empty file"
}

# rubocop and eslint exit with 1 when they corrected some problems but not all.
test_corrections_of_a_failing_formatter_are_kept() {
  fresh_dir
  echo original >a.sh
  make_stub first <<<'echo corrected >"$1"; exit 1'
  PATH="$DIR/bin:$PATH" fixy -f -c "$(priority_config)" a.sh
  assert_failure $RC "$OUT"
  assert_content a.sh 'corrected\n'
}

test_failing_additional_formatter_fails() {
  fresh_dir
  echo original >a.sh
  make_stub first <<<':'
  make_stub extra <<<'echo extra-is-broken >&2; exit 1'
  PATH="$DIR/bin:$PATH" fixy -f -c "$(priority_config)" a.sh
  assert_failure $RC "$OUT"
  assert_equals "$ERR" "extra failed on $DIR/a.sh"$'\n'"extra-is-broken"
}

# A pyenv shim exits with 127 when the active Python version lacks the tool.
test_missing_tools_are_no_failure() {
  fresh_dir
  echo 'x=1' >a.sh
  make_bare_path jq
  local config="$(priority_config)" name
  PATH="$BARE_PATH" fixy -f -c "$config" a.sh
  assert_success $RC "$OUT"
  assert_contains "$OUT" "Install one of: first second"

  for name in first second extra; do
    make_stub $name <<<'echo "pyenv: command not found" >&2; exit 127'
  done
  PATH="$DIR/bin:$BARE_PATH" fixy -f -c "$config" a.sh
  assert_success $RC "$OUT"
  assert_equals "$ERR" ""

  # Neither PATH nor HOME holds a keep-sorted.
  PATH="$BARE_PATH" fixy --sorted --verbose a.sh
  assert_success $RC "$OUT"
  assert_contains "$OUT" "keep-sorted not found"
}

# "go install" puts keep-sorted in GOBIN, else in the first GOPATH directory, else
# in ~/go. None of them has to be in PATH, but a copy that is in PATH wins.
test_keep_sorted_is_found_in_path_and_where_go_installs_it() {
  fresh_dir
  make_bare_path jq
  local place
  for place in home/go/bin gopath/bin gobin on-path; do
    mkdir -p "$place"
    stand_in "$place/keep-sorted" <<<"echo $place >\"\$1\""
  done
  echo original >a.txt

  HOME="$DIR/home" PATH="$BARE_PATH" fixy --sorted a.txt
  assert_content a.txt 'home/go/bin\n' "$OUT"

  local -x GOPATH="$DIR/gopath:$DIR/other"
  HOME="$DIR/home" PATH="$BARE_PATH" fixy --sorted a.txt
  assert_content a.txt 'gopath/bin\n' "$OUT"

  local -x GOBIN="$DIR/gobin"
  HOME="$DIR/home" PATH="$BARE_PATH" fixy --sorted a.txt
  assert_content a.txt 'gobin\n' "$OUT"

  HOME="$DIR/home" PATH="$BARE_PATH:$DIR/on-path" fixy --sorted a.txt
  assert_content a.txt 'on-path\n' "$OUT"
}

test_keep_sorted_runs_by_default() {
  fresh_dir
  mkdir bin
  stand_in bin/keep-sorted <<<'echo sorted >"$1"'
  echo original >a.txt
  PATH="$DIR/bin:$PATH" fixy --dry-run a.txt
  assert_content a.txt 'original\n' "A dry run sorted the file"
  PATH="$DIR/bin:$PATH" fixy a.txt
  assert_success $RC "$OUT"
  assert_content a.txt 'sorted\n'
}

# keep-sorted also fails after it has sorted a section that has an unknown option.
test_failing_keep_sorted_is_reported_and_undone() {
  fresh_dir
  mkdir bin
  stand_in bin/keep-sorted <<'EOF'
echo half-sorted >"$1"
echo "no matching end" >&2
exit 1
EOF
  local flag
  for flag in --sorted --all --parallel; do
    printf 'b\na\n' >a.txt
    PATH="$DIR/bin:$PATH" fixy $flag a.txt
    assert_failure $RC "fixy $flag: $OUT"
    assert_equals "$ERR" "keep-sorted failed on $DIR/a.txt"$'\n'"no matching end" "fixy $flag"
    assert_content a.txt 'b\na\n' "fixy $flag"
  done
}

# Without the library every tool looks missing, and fixy would blame jq for it.
test_library_that_cannot_be_loaded_is_the_only_error() {
  fresh_dir
  mkdir checkout
  cp "$FIXY" checkout/fixy
  local FIXY="$DIR/checkout/fixy"
  printf 'x  \n' >a.txt

  fixy a.txt
  assert_failure $RC "$OUT"
  assert_contains "$ERR" "no such file or directory: ${FIXY:h}/common.sh"
  assert_not_contains "$ERR" $'\n' "There is a second error"

  printf 'echo "library is broken" >&2\nreturn 1\n' >checkout/common.sh
  fixy a.txt
  assert_failure $RC "$OUT"
  assert_equals "$ERR" "library is broken"
  assert_content a.txt 'x  \n'
}

# ---------------------------------------------------------------------------
# Reading the config
# ---------------------------------------------------------------------------

test_config_is_read_by_one_process() {
  fresh_dir
  local reader real
  for reader in jq python3; do
    real="$(whence -p $reader)" || continue
    make_stub $reader <<EOF
echo run >>"$DIR/$reader.log"
exec "$real" "\$@"
EOF
    rm -rf bare
    make_bare_path
    ln -s "$DIR/bin/$reader" "$BARE_PATH/$reader"
    printf 'x  \n' | tee a.txt b.txt >c.txt
    PATH="$BARE_PATH" fixy a.txt b.txt c.txt
    assert_success $RC "$OUT"
    assert_content c.txt 'x\n'
    assert_equals "$(<$reader.log)" "run" "$reader ran more than once"
  done
  [[ -e jq.log || -e python3.log ]] || fail "Neither jq nor python3 is installed"
}

test_every_configured_extension_is_recognized() {
  (( $+commands[jq] && $+commands[python3] )) || { skip "needs jq and python3"; return }
  fresh_dir
  local config="$DOTFILES_DIR/config/fixy.json" ext language file with_jq
  local -a files languages
  for ext language in "${(@f)$(jq -r '.extensions | to_entries[] | .key, .value.language' $config)}"
  do
    # One directory each: "s" and "S" are the same name on a Mac.
    file="$((${#files} + 1))/x.$ext"
    [[ "$ext" == ([Mm]akefile|CMakeLists.txt) ]] && file="${file:h}/$ext"
    mkdir "${file:h}"
    echo 'x = 1' >"$file"
    files+=("$file")
    languages+=("Detected: $language (.$ext)")
  done
  assert_greater_than ${#files} 50

  fixy --dry-run --verbose $files
  assert_success $RC "$OUT"
  assert_equals "$(print -r -- "$OUT" | command grep -o 'Detected: .*')" "${(F)languages}"
  with_jq="$OUT"

  # The same run where jq is missing
  local -a tools=(keep-sorted ${(f)"$(jq -r '.formatters[].command' $config)"})
  make_bare_path python3 ${(k)commands[(I)(${(j:|:)tools})]}
  PATH="$BARE_PATH" fixy --dry-run --verbose $files
  assert_equals "$OUT" "$with_jq" "jq and python3 read the config differently"
}

test_unusable_config_is_an_error() {
  fresh_dir
  printf 'x  \n' >a.txt
  echo '{"extensions": ' >broken.json
  echo '{}' >empty.json
  : >blank.json
  local config reader
  for reader in jq python3; do
    (( $+commands[$reader] )) || continue
    rm -rf bare
    make_bare_path $reader
    for config in broken empty blank missing; do
      PATH="$BARE_PATH" fixy -c $config.json a.txt
      assert_failure $RC "$reader, $config.json"
      assert_contains "$ERR" "$config.json" "$reader"
    done
  done

  rm -rf bare
  make_bare_path
  PATH="$BARE_PATH" fixy a.txt
  assert_failure $RC "$OUT"
  assert_contains "$ERR" "neither jq nor python3"
  assert_content a.txt 'x  \n'
}

test_config_option_needs_a_file() {
  fresh_dir
  printf 'x  \n' >a.txt
  local option
  for option in -c --config --type; do
    fixy a.txt $option
    assert_failure $RC "fixy a.txt $option"
    assert_contains "$ERR" "$option requires an argument"
    assert_content a.txt 'x  \n'
  done
}

test_help_works_without_a_config() {
  fixy -c "$TEST_TMP_DIR/missing.json" --help
  assert_success $RC "$OUT"
  assert_contains "$OUT" "--config FILE"
}

# A name without a definition is skipped, and an unknown field is never read, so
# fixy itself reports neither.
test_config_has_no_dangling_names_or_unknown_fields() {
  (( $+commands[jq] )) || { skip "jq not installed"; return }
  local problems
  problems=$(jq -r '
    .formatters as $defined
    | (.extensions | to_entries[] | .key as $ext | .value
        | ((.formatters + (.additional // []))[] | select($defined[.] == null)
            | "\($ext): \(.) is not defined"),
          (keys - ["additional", "formatters", "language"] | .[] | "\($ext): unknown field \(.)")),
      ($defined | to_entries[] | .key as $name | .value
        | (if .command == "internal" then ["command"] else ["command", "format_args"] end) as $read
        | (keys - $read - ["description"] | .[] | "\($name): unknown field \(.)"),
          ($read - keys | .[] | "\($name): no \(.)"))
  ' "$DOTFILES_DIR/config/fixy.json") || fail "jq cannot read config/fixy.json"
  assert_equals "$problems" ""
}

test_every_defined_formatter_is_used() {
  (( $+commands[jq] )) || { skip "jq not installed"; return }
  local unused
  unused=$(jq -r '
    [.extensions[] | (.formatters + (.additional // []))[]] as $used
    | .formatters | keys - $used | .[]
  ' "$DOTFILES_DIR/config/fixy.json") || fail "jq cannot read config/fixy.json"
  assert_equals "$unused" "" "No extension uses these formatters"
}

# ---------------------------------------------------------------------------
# File names, modes and links
# ---------------------------------------------------------------------------

test_file_names_are_never_evaluated() {
  fresh_dir
  local -a names=(
    "a';touch PWNED;'.txt" 'b$(touch PWNED).txt' 'c`touch PWNED`.txt' "it's.txt" 'a b.txt'
    '-n.txt' '{file} & \; "x".txt' 'é.txt'
  )
  local name
  for name in "${names[@]}"; do
    printf 'text  \n' >"./$name"
    fixy "./$name"
    assert_success $RC "$OUT"
    assert_content "./$name" 'text\n' "Trailing whitespace is left in $name"
  done
  [[ ! -e PWNED ]] || fail "A file name was run as a command"
}

# `python3 -c` imports modules from the working directory first.
test_python_modules_in_the_working_directory_are_not_loaded() {
  fresh_dir
  echo 'open("PWNED", "w")' >json.py
  echo 'x  ' >a.txt
  (( $+commands[python3] )) || { skip "python3 not installed"; return }
  make_bare_path python3
  PATH="$BARE_PATH" fixy a.txt
  assert_content a.txt 'x\n'
  [[ ! -e PWNED ]] || fail "fixy ran json.py from the working directory"
}

test_odd_names_reach_the_first_formatter_intact() {
  fresh_dir
  make_stub record <<<'printf "<%s>" "$@"'
  local config="$(single_formatter_config sh stub record "--style='{a: b, c: 1}' ~/x {file}")"
  local -a names=(
    "it's.sh" 'a b.sh' 'a;touch PWNED;.sh' 'a\;touch PWNED;.sh' '$HOME ~ {dotfiles}.sh'
  )
  local name
  for name in "${names[@]}"; do
    echo : >"$name"
    PATH="$DIR/bin:$PATH" fixy -f -c "$config" "$name"
    assert_contains "$OUT" "<--style={a: b, c: 1}><$HOME/x><$DIR/$name>"
  done
  [[ ! -e PWNED ]] || fail "A file name was run as a command"
}

test_executable_bit_and_inode_survive() {
  fresh_dir
  zmodload -F zsh/stat b:zstat
  local file
  printf '#!/bin/sh\necho hi  \n' >a.sh
  printf '#!/usr/bin/env python3\nprint( 1 )  \n' >a.py
  printf '#!/usr/bin/env lua\nprint( 1 )  \n' >a.lua
  printf '#!/usr/bin/env node\nf( 1 )  \n' >a.js
  printf 'a\tb  \n\n\n' >a.txt
  chmod 755 a.*
  local inode="$(zstat +inode a.txt)"
  fixy a.sh a.py a.lua a.js a.txt
  for file in a.sh a.py a.lua a.js a.txt; do
    [[ -x "$file" ]] || fail "$file is no longer executable"
  done
  assert_content a.txt 'a b\n'
  assert_equals "$(zstat +inode a.txt)" "$inode" "fixy replaced the file"
}

test_symlink_stays_a_link_and_its_target_is_formatted() {
  fresh_dir
  local ext
  for ext in txt sh py; do
    printf 'x=1  \n\n\n' >"real.$ext"
    ln -s "real.$ext" "link.$ext"
    fixy "link.$ext"
    assert_symlink_exists "link.$ext"
    [[ "$(<"real.$ext")" != *"  "* ]] || fail "The target of link.$ext is unchanged"
  done
}

test_neighbouring_tmp_file_is_left_alone() {
  fresh_dir
  printf 'a\tb\n' >a.txt
  echo mine >a.txt.tmp
  fixy a.txt
  assert_content a.txt 'a b\n'
  assert_content a.txt.tmp 'mine\n'
}

test_clean_file_keeps_its_mtime() {
  fresh_dir
  zmodload -F zsh/stat b:zstat
  echo clean >a.txt
  touch -t 202301010000 a.txt
  local before="$(zstat +mtime a.txt)"
  fixy a.txt
  assert_equals "$(zstat +mtime a.txt)" "$before"
}

# ---------------------------------------------------------------------------
# Which files are text, and what whitespace means in them
# ---------------------------------------------------------------------------

test_script_without_extension_is_formatted_however_it_is_named() {
  (( $+commands[shfmt] )) || { skip "shfmt not installed"; return }
  fresh_dir
  mkdir -p .hidden.dir
  local name
  for name in .hidden.dir/tool ./.hidden.dir/tool "$DIR/.hidden.dir/tool" tool; do
    printf '#!/bin/bash\nif true; then\n        echo    hi\nfi\n' >"$name"
    fixy "$name"
    assert_success $RC "$OUT"
    assert_content "$name" '#!/bin/bash\nif true; then\n  echo hi\nfi\n' "$name"
  done
}

test_shebang_decides_for_unknown_extensions() {
  fresh_dir
  local line
  for line in '#!/bin/sh' '#! /bin/bash -e' '#!/usr/bin/env zsh' '#!/usr/bin/env -S bash -x'; do
    print -r -- "$line" | tee tool >tool.command
    fixy --dry-run tool tool.command
    assert_contains "$OUT" "Would process: 2 files" "$line"
  done
  for line in '#!/usr/bin/env python3' '#!/usr/bin/env fish' '#!/bin/shx' 'plain /bin/sh'; do
    print -r -- "$line" >tool
    fixy --dry-run tool
    assert_contains "$OUT" "Skipped: 1 files" "$line"
  done
}

test_well_known_names_win_over_the_extension() {
  fresh_dir
  mkdir a.b
  echo 'all:' >a.b/Makefile
  echo 'project(x)' >a.b/CMakeLists.txt
  local file
  for file in a.b/Makefile ./a.b/Makefile "$DIR/a.b/Makefile"; do
    fixy --dry-run "$file"
    assert_contains "$OUT" "Detected: Makefile" "$file"
  done
  fixy --dry-run a.b/CMakeLists.txt
  assert_contains "$OUT" "Detected: CMake"
  fixy --dry-run --type text a.b/Makefile
  assert_contains "$OUT" "Detected: Text"
}

test_markdown_line_breaks_are_kept() {
  fresh_dir
  local ext
  for ext in md mdx; do
    printf 'a  \nb\n' >a.$ext
    fixy a.$ext
    assert_success $RC "$OUT"
    assert_content a.$ext 'a  \nb\n'
    fixy --trailing a.$ext
    assert_content a.$ext 'a\nb\n' "An explicit --trailing applies to any file"
  done
}

test_text_and_binary_files_are_told_apart() {
  fresh_dir
  mkdir database
  echo '{"a": 1}' >a.json
  echo 'x = 1' | tee metadata.py >database/ok.py
  printf 'caf\xc3\xa9 \xe2\x80\x94\n' >utf8.md
  fixy --dry-run a.json metadata.py database/ok.py utf8.md
  assert_contains "$OUT" "Would process: 4 files"
  assert_not_contains "$OUT" "Skipped"

  printf 'a  \n\0b  \n' >nul.txt
  fixy nul.txt
  assert_contains "$OUT" "Skipped: 1 files"
  assert_content nul.txt 'a  \n\0b  \n'
}

test_delimited_data_is_byte_identical() {
  fresh_dir
  local tsv='a\tb\t\n1\t2\t\n\t\t\n' csv='a,b \n"x\ty","\xe2\x80\x9cq\xe2\x80\x9d", \n'
  printf "$tsv" >a.tsv
  printf "$csv" >a.csv
  fixy a.tsv a.csv
  assert_content a.tsv "$tsv"
  assert_content a.csv "$csv"
  fixy -t -T -N -f a.tsv
  assert_content a.tsv "$tsv" "Naming the steps changed the data"
}

test_tab_indented_heredoc_still_ends() {
  fresh_dir
  printf '#!/bin/sh\nif :; then\n\tcat <<-EOF\n\tbody\n\tEOF\nfi\necho after\n' >a.sh
  chmod +x a.sh
  cp a.sh tool
  local file
  for file in a.sh tool; do
    fixy "$file"
    assert_equals "$("./$file" 2>&1)" $'body\nafter' "$file after formatting"
  done
}

# A recipe in a Makefile has to start with a tab, and gofmt indents with tabs.
test_significant_tabs_are_kept() {
  fresh_dir
  local recipe='all:\n\t@echo hi\n' go='package a\n\nfunc f() {\n\tprintln()\n}\n' flag
  for flag in --all --tabs; do
    printf "$recipe" | tee Makefile >a.mk
    printf "$go" >a.go
    fixy $flag Makefile a.mk a.go
    assert_success $RC "$OUT"
    assert_content Makefile "$recipe" "fixy $flag changed Makefile"
    assert_content a.mk "$recipe" "fixy $flag changed a.mk"
    assert_content a.go "$go" "fixy $flag changed a.go"
  done
}

test_tab_width_depends_on_the_language() {
  fresh_dir
  printf 'if x:\n\ty = 1\n' | tee a.py >a.txt
  fixy --tabs a.py a.txt
  assert_success $RC "$OUT"
  assert_content a.py 'if x:\n    y = 1\n'
  assert_content a.txt 'if x:\n  y = 1\n'
}

test_trailing_removes_carriage_returns() {
  fresh_dir
  printf 'a\r\nb \t\r\n\r\n' >a.txt
  fixy --trailing a.txt
  assert_success $RC "$OUT"
  assert_content a.txt 'a\nb\n\n'
}

test_tabs_in_code_are_left_to_the_formatter() {
  (( $+commands[stylua] )) || { skip "stylua not installed"; return }
  fresh_dir
  printf 'if x then\n\tprint("a\tb")\nend\n' >a.lua
  fixy a.lua
  assert_content a.lua 'if x then\n  print("a\tb")\nend\n'
  fixy --tabs a.lua
  assert_not_contains "$(<a.lua)" $'\t' "An explicit --tabs expands every tab"
}

test_smart_quotes_become_ascii() {
  local smart='\xe2\x80\x98a\xe2\x80\x99 \xe2\x80\x9cb\xe2\x80\x9d caf\xc3\xa9 \xe9\n'
  local ascii="'a' \"b\" caf\\xc3\\xa9 \\xe9\n"
  local flag
  for flag in --quotes --formatters --all; do
    fresh_dir
    printf "$smart" >a.txt
    fixy $flag a.txt
    assert_content a.txt "$ascii" "fixy $flag"
  done
  printf "$smart" >a.md
  fixy --quotes a.md
  assert_content a.md "$ascii" "An explicit --quotes applies to any file"
}

test_smart_quotes_in_code_and_prose_markup_are_kept() {
  fresh_dir
  local quoted='\xe2\x80\x9chi\xe2\x80\x9d'
  printf "print(\"$quoted\")\n" >a.py
  printf "$quoted\n" >a.md
  fixy a.py a.md
  assert_content a.py "print(\"$quoted\")\n"
  assert_content a.md "$quoted\n"
}

# ---------------------------------------------------------------------------
# Choosing files
# ---------------------------------------------------------------------------

# Create a repository like this one: with a config/fixy.json, a submodule entry, an
# ignored file, an ignored nested repository, a symlink, a deleted file and files on
# fixy's own ignore list.
make_repo() {
  fresh_dir
  git init -q .
  mkdir -p config sub build private src/neovim src/theme/nord/dark test/fixtures .git/info
  echo '{}' >config/fixy.json
  printf 'build/\nprivate/\n' >.gitignore
  git -C sub init -q .
  git -C private init -q .
  local file
  for file in é.txt sub/v.txt sub/untracked.txt build/out.txt private/p.txt gone.txt; do
    printf 'x  \n' >$file
  done
  printf '{"a":   1}\n' >src/neovim/lazy-lock.json
  printf 'x=1  \n' | tee src/theme/nord/dark/colors.sh test/fixtures/sample.sh >src/theme/own.sh
  ln -s sub/untracked.txt link.txt
  git -C sub add v.txt
  git -C private add p.txt
  git -C sub -c user.name=t -c user.email=t@example.com commit -qm initial
  git add . 2>/dev/null
  rm gone.txt
}

assert_only_own_files_formatted() {
  local file
  assert_success $RC "$OUT"
  assert_content é.txt 'x\n' "$1"
  for file in sub/v.txt sub/untracked.txt build/out.txt private/p.txt; do
    assert_content $file 'x  \n' "$1 changed $file"
  done
  assert_content src/neovim/lazy-lock.json '{"a":   1}\n' "$1 changed a generated file"
  assert_content src/theme/nord/dark/colors.sh 'x=1  \n' "$1 changed a generated theme"
  assert_content test/fixtures/sample.sh 'x=1  \n' "$1 changed a fixture"
  assert_content src/theme/own.sh 'x=1\n' "$1 skipped a theme script"
  assert_not_contains "$OUT" "No files match"
}

test_no_arguments_formats_only_tracked_files() {
  make_repo
  assert_contains "$(git ls-files --stage sub)" "160000"
  echo 'y  ' >untracked.txt
  fixy
  assert_only_own_files_formatted "fixy without arguments"
  assert_content untracked.txt 'y  \n'
}

test_directory_argument_respects_gitignore() {
  make_repo
  echo 'y  ' >untracked.txt
  fixy .
  assert_only_own_files_formatted "fixy ."
  assert_content untracked.txt 'y\n'
}

test_submodule_and_nested_repo_can_be_named() {
  make_repo
  fixy sub private/
  assert_content sub/v.txt 'x\n'
  assert_content private/p.txt 'x\n'
}

test_ignored_directory_is_reported() {
  make_repo
  fixy build
  assert_content build/out.txt 'x  \n'
  assert_contains "$OUT" "No files to format in build"
}

test_ignore_list_does_not_apply_to_a_named_file() {
  make_repo
  fixy src/theme/nord/dark/colors.sh
  assert_content src/theme/nord/dark/colors.sh 'x=1\n'
}

test_ignore_list_applies_from_any_working_directory() {
  make_repo
  cd "$TEST_TMP_DIR"
  fixy "$DIR/src/theme/nord"
  assert_contains "$OUT" "No files to format in $DIR/src/theme/nord"
  assert_contains "$OUT" "the config's ignore list"
  assert_content "$DIR/src/theme/nord/dark/colors.sh" 'x=1  \n'
  cd "$DIR/src/theme/nord"
  fixy .
  assert_content dark/colors.sh 'x=1  \n'
}

# The list names generated files of this repository. Another project can have sources
# under the same paths.
test_ignore_list_does_not_apply_to_other_repositories() {
  make_repo
  rm config/fixy.json
  fixy
  assert_success $RC "$OUT"
  assert_content src/theme/nord/dark/colors.sh 'x=1\n' "fixy skipped src/theme"
  printf 'x=1  \n' >src/theme/nord/dark/colors.sh
  fixy src
  assert_content src/theme/nord/dark/colors.sh 'x=1\n' "fixy src skipped src/theme"
}

test_ignore_list_of_a_given_config_applies_everywhere() {
  fresh_dir
  git init -q .
  mkdir notes
  printf 'x  \n' | tee notes/a.txt >notes/b.txt
  echo '{"ignore": ["notes/a.*"], "extensions": {"txt": {"language": "Text"}}}' >my.json
  fixy --config my.json notes
  assert_success $RC "$OUT"
  assert_content notes/a.txt 'x  \n'
  assert_content notes/b.txt 'x\n'
}

test_directory_outside_git_skips_dependencies() {
  fresh_dir
  export GIT_CEILING_DIRECTORIES="${DIR:h}"
  mkdir -p tree/src tree/node_modules/m
  printf 'x  \n' | tee tree/src/a.txt >tree/node_modules/m/b.txt
  fixy tree
  unset GIT_CEILING_DIRECTORIES
  assert_content tree/src/a.txt 'x\n'
  assert_content tree/node_modules/m/b.txt 'x  \n'
}

# ---------------------------------------------------------------------------
# Command line
# ---------------------------------------------------------------------------

test_dry_run_names_the_file_and_changes_nothing() {
  fresh_dir
  printf "$UGLY_PY" >a.py
  fixy --dry-run a.py
  assert_success $RC "$OUT"
  assert_contains "$OUT" "[DRY RUN]"
  assert_contains "$OUT" "a.py"
  assert_content a.py "$UGLY_PY"
}

test_help_documents_every_mode() {
  fixy --help
  assert_success $RC
  local flag
  for flag in --all --trailing --tabs --quotes --formatters --sorted --newline --dry-run; do
    assert_contains "$OUT" "$flag"
  done
}

# Debian and Ubuntu have the column command in an extra package.
test_help_lists_every_extension_without_the_column_command() {
  fresh_dir
  make_bare_path jq
  PATH="$BARE_PATH" fixy --help
  assert_success $RC
  assert_empty "$ERR"
  local -a listed=(${=${OUT#*SUPPORTED EXTENSIONS:}%%SUPPORTED TYPES*})
  local -a expected=($(jq -r '.extensions | keys[]' "$DOTFILES_DIR/config/fixy.json"))
  assert_greater_than ${#expected} 20
  assert_equals "${(j: :)${(@o)listed}}" "${(j: :)${(@o)expected}}"
}

# Print what fixy documents: the comment at the top of the script, then --help.
documentation() {
  local line
  while IFS= read -r line && [[ "$line" == \#* ]]; do
    print -r -- "${line#\#}"
  done <"$FIXY"
  "$FIXY" --help
}

test_documented_examples_work_as_written() {
  fresh_dir
  git init -q .
  mkdir src
  touch file.{py,js,cpp} main.cpp script{,.sh} src/a.py README.md config.yaml Dockerfile
  local example
  local -a examples=(${(M)${(f)"$(documentation)"}:#(| )  fixy(| [^\[]*)})
  assert_greater_than ${#examples} 10
  for example in "${(@)examples%%\#*}"; do
    eval "$example --dry-run"
    assert_success $RC "$example"$'\n'"$OUT"
  done
}

test_documented_default_is_what_runs_without_options() {
  fresh_dir
  local line
  local -a lines=(${(M)${(f)"$(documentation)"}:#*\(default\)*})
  assert_equals ${#lines} 2 "The script and --help each name one default: ${(F)lines}"
  # A text file without a final newline is changed by --all but not by --formatters.
  printf 'x' >default.txt
  fixy default.txt
  for line in "${lines[@]}"; do
    printf 'x' >a.txt
    fixy ${(M)${=line}:#--*} a.txt
    assert_success $RC "$OUT"
    cmp default.txt a.txt || fail "This is not what fixy does without options: $line"
  done
}

test_several_files_sequentially_and_in_parallel() {
  local flag
  for flag in --all --parallel; do
    fresh_dir
    printf 'one  \n' >1.txt
    printf 'two  \n' >2.txt
    fixy $flag 1.txt 2.txt
    assert_success $RC "$OUT"
    assert_contains "$OUT" "Processed: 2 files"
    assert_content 1.txt 'one\n'
    assert_content 2.txt 'two\n'
  done
}

# Each formatter waits for a second one, which shows that two run at the same time, and then
# long enough for a third one to start.
test_parallel_runs_no_more_than_the_given_number_of_jobs() {
  fresh_dir
  mkdir bin
  stand_in bin/slow <<EOF
echo 1 >>"$DIR/log"
tries=0
while [ "\$(grep -c . "$DIR/log")" -lt 2 ]; do
  [ "\$tries" -lt 200 ] || exit 1
  tries=\$((tries + 1))
  sleep 0.05
done
sleep 0.3
echo -1 >>"$DIR/log"
EOF
  touch {1..6}.sh
  local config="$(single_formatter_config sh slow slow '{file}')"
  PATH="$DIR/bin:$PATH" fixy -f -c "$config" -p 2 {1..6}.sh
  assert_success $RC "$OUT"
  assert_contains "$OUT" "Processed: 6 files"
  local change running=0 most=0
  for change in $(<log); do
    (( running += change, most = running > most ? running : most, 1 ))
  done
  assert_equals $running 0 "Some formatters were still running"
  assert_less_than $most 3 "More than two formatters ran at the same time"
}

test_zero_parallel_jobs_are_an_error() {
  fresh_dir
  printf 'x  \n' >a.txt
  "$FIXY" --parallel 0 a.txt >out 2>err </dev/null &
  wait_for_fixy $!
  assert_failure $RC "$(<out)"
  assert_contains "$(<err)" "--parallel"
  assert_content a.txt 'x  \n'
}

run_test_functions

cd "$TEST_TMP_DIR"
cleanup_test
run_tests
exit $?
