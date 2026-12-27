#!/usr/bin/env zsh
# Unit tests for the tool configs in src/language: each one is loaded by its own tool.

source "${0:A:h:h:h}/lib/test_helpers.zsh"

LANGUAGE_DIR="${DOTFILES_DIR}/src/language"
WORK="$(mktemp -d "${TEST_TMP_DIR:A}/language.XXXXXX")" || exit 1

# The tools look for user configs and caches under HOME. pyenv shims need the real root.
export PYENV_ROOT="${PYENV_ROOT:-$HOME/.pyenv}"
export HOME="$WORK/home"
export XDG_CONFIG_HOME="$HOME/.config" XDG_CACHE_HOME="$HOME/.cache"
export XDG_STATE_HOME="$HOME/.local/state"
mkdir -p "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_STATE_HOME"

# A command can be on PATH and still not run (a pyenv shim, the Xcode stubs).
tool_runs() {
  "$1" "${2:---version}" >/dev/null 2>&1
}

# A line of exactly $1 characters: $2, filler, $3.
padded_line() {
  local -i fill=$(($1 - ${#2} - ${#3}))
  print -r -- "$2${(l:$fill::a:)}$3"
}

test_ruff_config() {
  tool_runs ruff || { skip "ruff is not installed"; return; }
  local dir="$WORK/ruff" out rc
  local -a check=(ruff check --no-cache --config "$LANGUAGE_DIR/ruff.toml")
  mkdir -p "$dir"

  padded_line 100 'x = "' '"' >"$dir/fits.py"
  out="$("${check[@]}" "$dir/fits.py" 2>&1)"
  assert_equals "$?" 0 "A 100-character line should pass: $out"

  padded_line 101 'x = "' '"' >"$dir/long.py"
  print -r -- $'import sys\nimport os\n\nprint(os, sys)' >"$dir/imports.py"
  out="$("${check[@]}" --output-format concise "$dir/long.py" "$dir/imports.py" 2>&1)"
  rc=$?
  assert_equals "$rc" 1 "Violations should fail the check"
  assert_contains "$out" "E501" "A 101-character line should be reported"
  assert_contains "$out" "I001" "Unsorted imports should be reported"

  print -r -- "x = 'a'" >"$dir/quotes.py"
  out="$(ruff format --no-cache --config "$LANGUAGE_DIR/ruff.toml" - <"$dir/quotes.py" 2>&1)"
  assert_equals "$out" 'x = "a"' "The formatter should use double quotes"
}

# setup.py promises Python 3.9 for src/cortex. Every other project keeps its own version, because
# this config is also ~/.ruff.toml.
test_ruff_target_version() {
  tool_runs ruff || { skip "ruff is not installed"; return; }
  local dir="$WORK/ruff_target" out
  mkdir -p "$dir/src/cortex/cortex" "$dir/other"
  print -r -- $'import sys\n\nmatch sys.argv:\n    case []:\n        pass' >"$dir/other/new.py"
  cp "$dir/other/new.py" "$dir/src/cortex/cortex/new.py"
  print -r -- $'[project]\nname = "other"\nversion = "1"\nrequires-python = ">=3.12"' \
    >"$dir/other/pyproject.toml"

  # As CI runs it, and as ruff finds it when it is linked into a parent directory.
  out="$(cd "$dir" && ruff check --no-cache --config "$LANGUAGE_DIR/ruff.toml" src/cortex 2>&1)"
  assert_equals "$?" 1 "Python 3.10 syntax should fail in src/cortex: $out"
  assert_contains "$out" "Python 3.9" "ruff should name the version it checks against"

  ln -s "$LANGUAGE_DIR/ruff.toml" "$dir/.ruff.toml"
  out="$(cd "$dir" && ruff check --no-cache src/cortex 2>&1)"
  assert_equals "$?" 1 "The linked config should reject it too: $out"
  out="$(cd "$dir" && ruff check --no-cache other 2>&1)"
  assert_equals "$?" 0 "A project for Python 3.12 may use its syntax: $out"
}

test_stylua_config() {
  tool_runs stylua || { skip "stylua is not installed"; return; }
  local out
  local -a format=(stylua --no-editorconfig --config-path "$LANGUAGE_DIR/stylua.toml" -)

  # 97 characters: stays on one line at 100 columns, is split at 80.
  local wide="$(padded_line 97 'local x = call("' '", "b")')"
  out="$(print -r -- "$wide" | "${format[@]}" 2>&1)"
  assert_equals "$out" "$wide" "A 97-character call should stay on one line"

  out="$(print -r -- $'if a then\n\tb()\nend' | "${format[@]}" 2>&1)"
  assert_equals "$out" $'if a then\n  b()\nend' "A tab should become two spaces"
}

test_clang_format_config() {
  tool_runs clang-format || { skip "clang-format is not installed"; return; }
  local out
  out="$(clang-format "--style=file:$LANGUAGE_DIR/.clang-format" --dump-config 2>&1)"
  assert_equals "$?" 0 "clang-format should accept the config: $out"
  assert_match "$out" $'ColumnLimit: +100\n' "The column limit should be 100"
  assert_match "$out" $'IndentWidth: +2\n' "Google style indents by 2"
}

# clangd reads its user config from a different place on each system.
test_clangd_config() {
  tool_runs clangd || { skip "clangd is not installed"; return; }
  local dir="$WORK/clangd" user_dir="$XDG_CONFIG_HOME/clangd" file out
  [[ "$OSTYPE" == darwin* ]] && user_dir="$HOME/Library/Preferences/clangd"
  mkdir -p "$dir/cxx20" "$user_dir"
  ln -s "$LANGUAGE_DIR/clangd_config.yaml" "$user_dir/config.yaml"

  print -r -- 'int main(void) { return 0; }' >"$dir/plain.c"
  print -r -- 'int main() { return 0; }' >"$dir/plain.cpp"
  # A project that chose C++20 in its compilation database.
  print -r -- 'static_assert(__cplusplus > 201703L, "not C++20"); int main() {}' \
    >"$dir/cxx20/main.cpp"
  print -r -- "[{\"directory\": \"$dir/cxx20\", \"file\": \"main.cpp\"," \
    '"command": "c++ -std=c++20 -c main.cpp"}]' >"$dir/cxx20/compile_commands.json"

  for file in plain.c plain.cpp cxx20/main.cpp; do
    out="$(clangd --log=verbose "--check=$dir/$file" 2>&1)"
    assert_equals "$?" 0 "clangd should find no errors in $file: $(print -r -- "$out" | grep '^E')"
    assert_contains "$out" "Loading config file at $user_dir/config.yaml" \
      "clangd should load the config for $file"
    assert_not_contains "$out" "config error" "The config should have no errors"
    assert_not_contains "$out" "config warning" "The config should have no warnings"
  done
}

test_latexmkrc_syntax() {
  tool_runs perl || { skip "perl is not installed"; return; }
  local out
  out="$(perl -c "$LANGUAGE_DIR/latexmkrc" 2>&1)"
  assert_equals "$?" 0 "latexmkrc should be valid Perl: $out"
}

# Compiling a document must not run commands that the document contains, with any engine.
test_latexmkrc_shell_escape() {
  tool_runs latexmk -v || { skip "latexmk is not installed"; return; }
  local dir="$WORK/escape" engine flag out
  local -A engines=(lualatex -lualatex pdflatex -pdf xelatex -xelatex)
  mkdir -p "$dir"
  cd "$dir" || return 1

  for engine flag in "${(@kv)engines}"; do
    tool_runs "$engine" || { skip "$engine is not installed"; continue; }
    # Without a document class or text the engines load no fonts, which is slow in a new HOME.
    print -r -- '\ifdefined\directlua\directlua{os.execute("touch ran-\jobname")}' \
      '\else\immediate\write18{touch ran-\jobname}\fi' \
      '\shipout\hbox{}\csname @@end\endcsname' >"$engine.tex"

    out="$(latexmk -norc -r "$LANGUAGE_DIR/latexmkrc" "$flag" "$engine.tex" 2>&1)"
    assert_file_exists "$engine.pdf" "$engine should build the document: $out"
    [[ ! -e "ran-$engine" ]] || fail "$engine ran a command from the document"

    # The documented way to opt in, which also shows that the document would run its command.
    out="$(latexmk -norc -r "$LANGUAGE_DIR/latexmkrc" -g "$flag" -shell-escape \
      "$engine.tex" 2>&1)"
    assert_file_exists "ran-$engine" "-shell-escape should opt in for $engine: $out"
  done
  cd "$TEST_TMP_DIR"
}

# A .bbl that came without its .bib cannot be generated again.
test_latexmkrc_clean_bbl() {
  tool_runs latexmk -v || { skip "latexmk is not installed"; return; }
  tool_runs pdflatex || { skip "pdflatex is not installed"; return; }
  tool_runs bibtex || { skip "bibtex is not installed"; return; }
  local dir="$WORK/bbl" name out
  local -a build=(latexmk -norc -r "$LANGUAGE_DIR/latexmkrc" -pdf)
  mkdir -p "$dir"
  cd "$dir" || return 1

  for name in shipped generated; do
    print -r -- '\documentclass{article}\begin{document}\cite{k}' \
      "\\bibliographystyle{plain}\\bibliography{$name}\\end{document}" >"$name.tex"
  done
  print -r -- '\begin{thebibliography}{1}\bibitem{k} A.\end{thebibliography}' >shipped.bbl
  print -r -- '@misc{k, title = {A}, author = {B}, year = 2020}' >generated.bib

  for name in shipped generated; do
    out="$("${build[@]}" "$name.tex" 2>&1)"
    assert_file_exists "$name.pdf" "The $name document should build: $out"
    assert_file_exists "$name.bbl" "The $name document should have a bibliography"
    "${build[@]}" -c "$name.tex" >/dev/null 2>&1
    [[ ! -e "$name.aux" ]] || fail "latexmk -c should delete $name.aux"
  done
  assert_file_exists shipped.bbl "latexmk -c should keep a .bbl that has no .bib"
  [[ ! -e generated.bbl ]] || fail "latexmk -c should delete a .bbl it can generate again"
  cd "$TEST_TMP_DIR"
}

# latexmk has no glossary support of its own.
test_latexmkrc_glossaries() {
  tool_runs latexmk -v || { skip "latexmk is not installed"; return; }
  tool_runs pdflatex || { skip "pdflatex is not installed"; return; }
  tool_runs makeglossaries || { skip "makeglossaries is not installed"; return; }
  kpsewhich glossaries.sty >/dev/null || { skip "the glossaries package is not installed"; return; }
  local dir="$WORK/glossary" ext out
  local -a build=(latexmk -norc -r "$LANGUAGE_DIR/latexmkrc" -pdf)
  mkdir -p "$dir"
  cd "$dir" || return 1

  print -r -- '\documentclass{article}\usepackage[acronym]{glossaries}\makeglossaries' \
    '\newglossaryentry{term}{name=term, description={a word}}\newacronym{abc}{ABC}{a b c}' \
    '\begin{document}\gls{term} \gls{abc}\printglossaries\end{document}' >terms.tex
  out="$("${build[@]}" -outdir=out terms.tex 2>&1)"
  assert_equals "$?" 0 "The document should build: $out"
  for ext in gls acr; do
    assert_contains "$(cat "out/terms.$ext" 2>&1)" '\glossentry' "$ext should hold the entries"
  done

  # The doc package writes a .glo file for its change history, which makeglossaries cannot read.
  print -r -- '\documentclass{ltxdoc}\RecordChanges\begin{document}' \
    '\changes{v1}{2020/01/01}{Rewritten}text\PrintChanges\end{document}' >changes.tex
  out="$("${build[@]}" changes.tex 2>&1)"
  assert_equals "$?" 0 "A change history should not fail the build: $out"
  assert_contains "$(cat changes.gls 2>&1)" "Rewritten" "The change history should be sorted"
  cd "$TEST_TMP_DIR"
}

# Poll until file $1 has at least $2 lines that match $3, for up to 60 seconds.
wait_for_lines() {
  local -i tries=600 found
  while ((tries-- > 0)); do
    found="$(grep -c -- "$3" "$1" 2>/dev/null)"
    ((found >= $2)) && return 0
    sleep 0.1
  done
  return 1
}

# A PDF viewer that does not handle the hangup signal is closed by it.
test_latexmkrc_does_not_signal_viewer() {
  tool_runs latexmk -v || { skip "latexmk is not installed"; return; }
  tool_runs pdflatex || { skip "pdflatex is not installed"; return; }
  local dir="$WORK/viewer" log latexmk_pid
  log="$dir/log"
  mkdir -p "$dir"
  cd "$dir" || return 1
  print -r -- '\shipout\hbox{}\csname @@end\endcsname' >viewed.tex
  # This viewer counts hangup signals and reports them when it is asked to. It also stops when
  # its directory is gone. Its full path is for the runner, which looks for the directory of a
  # test in command lines: latexmk gives the viewer a process group of its own, so it survives
  # when this test is killed.
  cat >viewer.pl <<'EOF'
my $hangups = 0;
$SIG{HUP} = sub { $hangups++ };
sub put { open(my $file, '>', $_[0]); print $file "$_[1]\n"; close $file }
put('started', $$);
while (-e 'viewed.tex' && !-e 'ask') { select(undef, undef, undef, 0.1) }
put('answer', "hangups: $hangups");
EOF

  latexmk -norc -r "$LANGUAGE_DIR/latexmkrc" -pdf -pvc -e '$| = 1; $sleep_time = 1;' \
    -e "\$pdf_previewer = 'perl \"$dir/viewer.pl\" %S';" viewed.tex \
    >"$log" 2>&1 </dev/null &
  latexmk_pid=$!
  if wait_for_lines "$log" 1 '=== Watching' && wait_for_lines started 1 '[0-9]'; then
    print -r -- '% changed' >>viewed.tex
    wait_for_lines "$log" 2 '=== Watching' || fail "latexmk did not rebuild: $(<"$log")"
    : >ask
    wait_for_lines answer 1 'hangups' || fail "The viewer did not answer"
    assert_equals "$(cat answer 2>&1)" "hangups: 0" "A rebuild should not signal the viewer"
  else
    fail "latexmk -pvc did not start the viewer: $(<"$log")"
  fi
  kill "$latexmk_pid" 2>/dev/null
  wait "$latexmk_pid" 2>/dev/null
  # The directory of a failed test is kept, so a viewer that started late needs this to stop.
  : >ask
  cd "$TEST_TMP_DIR"
}

# With --debug every bibliography run prints biber's internals.
test_latexmkrc_biber_command() {
  tool_runs latexmk -v || { skip "latexmk is not installed"; return; }
  tool_runs pdflatex || { skip "pdflatex is not installed"; return; }
  local dir="$WORK/biber" out
  mkdir -p "$dir/bin"
  cd "$dir" || return 1
  # The real biber unpacks itself into a new HOME, which takes long.
  print -r -- $'#!/bin/sh\necho "$@" >biber.args\n: >cited.bbl' >bin/biber
  chmod +x bin/biber
  print -r -- '\newwrite\bcf\immediate\openout\bcf=\jobname.bcf \immediate\closeout\bcf' \
    '\openin0=\jobname.bbl \ifeof0 \immediate\write16{No file \jobname.bbl.}\fi' \
    '\shipout\hbox{}\csname @@end\endcsname' >cited.tex
  out="$(PATH="$dir/bin:$PATH" latexmk -norc -r "$LANGUAGE_DIR/latexmkrc" -pdf cited.tex 2>&1)"
  assert_file_exists biber.args "latexmk should run biber: $out"
  assert_not_contains "$(cat biber.args 2>&1)" "debug" "biber should not run in debug mode"
  cd "$TEST_TMP_DIR"
}

test_markdownlint_config() {
  tool_runs markdownlint || { skip "markdownlint is not installed"; return; }
  local dir="$WORK/markdown" rule out
  mkdir -p "$dir"

  # Line length, bare URLs and blank lines around blocks are left alone on purpose.
  { print -r -- $'# Title\ntext https://example.com'; padded_line 150 'long ' ''; } >"$dir/good.md"
  print -r -- $'\n[Title](#title) and [a link][ref]\n\n| a | b |\n| - | - |\n| 1 | 2 |' \
    >>"$dir/good.md"
  print -r -- $'\n[ref]: https://example.com' >>"$dir/good.md"
  out="$(markdownlint --config "$LANGUAGE_DIR/markdownlint.json" "$dir/good.md" 2>&1)"
  assert_equals "$?" 0 "A document within the policy should pass: $out"

  print -rn -- $'Title\n=====\n\n# ATX\n\ntrailing \n\n\n[ spaced ](a.md) [empty]()' >"$dir/bad.md"
  # A blank line, then: reversed link, spaced emphasis, dead fragment, undefined and unused
  # references, and a table row with a missing cell.
  print -rn -- $'\n\n(text)[a.md] and ** spaced ** and [gone](#gone) and [text][undefined]' \
    $'\n\n[unused]: a.md\n\n| a | b |\n| - | - |\n| 1 |' >>"$dir/bad.md"
  out="$(markdownlint --config "$LANGUAGE_DIR/markdownlint.json" "$dir/bad.md" 2>&1)"
  assert_equals "$?" 1 "A document that breaks the rules should fail: $out"
  for rule in MD003 MD009 MD011 MD012 MD037 MD039 MD042 MD047 MD051 MD052 MD053 MD056; do
    assert_contains "$out" "$rule" "$rule should be enabled"
  done
}

# black ignores a pyproject.toml above the repository root, but reads ~/.config/black everywhere.
test_black_config() {
  tool_runs black || { skip "black is not installed"; return; }
  local dir="$WORK/black" out
  mkdir -p "$dir/.git"
  ln -s "$LANGUAGE_DIR/pyproject.toml" "$XDG_CONFIG_HOME/black"

  padded_line 95 'x = call("' '", 1)' >"$dir/wide.py"
  print -r -- "x = {  'a':1 }" >"$dir/schema_pb2.py"
  out="$(black --check "$dir" 2>&1)"
  assert_equals "$?" 0 "A 95-character line and generated code should pass: $out"

  padded_line 101 'x = call("' '", 1)' >"$dir/wide.py"
  out="$(black --check "$dir" 2>&1)"
  assert_equals "$?" 1 "A 101-character line should be reformatted: $out"
}

# isort.cfg is linked to ~/.isort.cfg, and isort reads its [settings] only under that name.
# [tool.isort] in pyproject.toml has to give the same result.
test_isort_config() {
  tool_runs isort || { skip "isort is not installed"; return; }
  local dir="$WORK/isort" config linked out
  mkdir -p "$dir"

  for config in "$LANGUAGE_DIR"/{pyproject.toml,isort.cfg}(N); do
    linked="$dir/${${config:t}/#isort.cfg/.isort.cfg}"
    ln -s "$config" "$linked"
    padded_line 95 'from os import ' ', path' >"$dir/wide.py"
    out="$(isort --settings-file "$linked" --check "$dir/wide.py" 2>&1)"
    assert_equals "$?" 0 "${config:t}: a 95-character import should stay on one line: $out"

    padded_line 101 'from os import ' ', path' >"$dir/wide.py"
    out="$(isort --settings-file "$linked" --stdout "$dir/wide.py" 2>&1)"
    assert_contains "$out" $'from os import (\n    ' \
      "${config:t}: a longer import should wrap as black does"
  done
}

test_language_readme() {
  local config listed
  local -a configs=("$LANGUAGE_DIR"/*(D.N:t))
  configs=(${configs:#README.md})
  assert_not_empty "$configs" "src/language should hold configs"
  listed="$(sed -n 's/^| `\([^`]*\)`.*/<\1>/p' "$LANGUAGE_DIR/README.md")"
  for config in $configs; do
    assert_contains "$listed" "<$config>" "README's table should list $config"
  done
  for config in ${${(f)listed}//[<>]/}; do
    assert_file_exists "$LANGUAGE_DIR/$config" "README's table lists $config"
  done
}

# A dry run prints every link and makes none. Some links exist on one system only, and the list
# marks those with a comment. The list is checked for both systems.
test_language_readme_links() {
  local system other out linked listed bin="$WORK/uname"
  mkdir -p "$bin"
  print -r -- $'#!/bin/sh\necho "$FAKE_SYSTEM"' >"$bin/uname"
  chmod +x "$bin/uname"

  for system other in Darwin Linux Linux macOS; do
    out="$(FAKE_SYSTEM="$system" PATH="$bin:$PATH" \
      zsh -f "$DOTFILES_DIR/src/setup/symlinks.sh" --dry-run 2>&1)"
    assert_equals "$?" 0 "symlinks.sh --dry-run should succeed on $system: $out"
    linked="$(print -r -- "$out" | awk -v home="$HOME/" -v configs="$LANGUAGE_DIR/" '
      sub(/^ *From: +/, "") { ours = index($0, configs) == 1 }
      sub(/^ *To: +/, "") && ours { print "~/" substr($0, length(home) + 1) }' | sort)"
    assert_not_empty "$linked" "symlinks.sh should link the configs on $system"
    listed="$(grep -v "# On $other\$" "$LANGUAGE_DIR/README.md" |
      sed -n 's/^\(~[^ ]*\).*/\1/p' | sort)"
    assert_equals "$listed" "$linked" "README should list the links that are made on $system"
  done
}

run_test_functions
run_tests
