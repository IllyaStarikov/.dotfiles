#!/usr/bin/env zsh
# Checks of the test suite as a whole: the runner reaches every test file, the README files
# below test/ name files, options and variables that exist, every fixture is used, and no test
# changes macOS settings or leaves its temporary directory behind.

source "${0:A:h:h:h}/lib/test_helpers.zsh"

cd "$DOTFILES_DIR" || exit 1
readonly READMES=(test/**/README.md)

# Let the runner look for the tests it would run, and print its answer. Every test is excluded,
# so that none runs: the answer is "No tests to run" unless something is wrong with an argument.
# Usage: selection <runner arguments>
selection() {
  zsh test/runner.zsh "$@" --exclude . 2>&1 </dev/null
}

# Print the lines of the code blocks in Markdown files. Usage: code_lines <file>...
code_lines() {
  awk 'FNR == 1 { code = 0 } /^ *```/ { code = !code; next } code' "$@"
}

# Print the names that start the entries in the section "Files" of a README, which can be the
# rows of a table or the items of a list. Usage: listed_files <file>
listed_files() {
  awk -F '`' '/^#/ { files = /^##+ Files$/ } files && /^(\| |- )`/ { print $2 }' "$1"
}

test_the_runner_reaches_every_test_file() {
  local -a files=(test/**/*.(zsh|sh)(N.))
  # Not tests: the helpers, the sample files, the runners, and what e2e/runner.zsh starts in a
  # container.
  files=("${(@)files:#test/((lib|fixtures)/*|runner.zsh|e2e/(runner|docker-e2e-test).zsh)}")
  assert_greater_than "${#files}" 50 "the test files should be found"
  assert_match "$(selection --all "${(@)files#test/}")" "^No tests to run"
}

test_links_lead_to_files() {
  local readme link
  local -i checked=0
  for readme in $READMES; do
    # Without the ones to a web page or to a heading of the same file
    for link in ${(f)"$(grep -oE '\]\([^)#]+' "$readme" | sed 's/^](//' | grep -v '://')"}; do
      checked+=1
      [[ -e "${readme:h}/$link" ]] || fail "$readme links to $link, which does not exist"
    done
  done
  assert_greater_than $checked 5 "the links should be found"
}

test_files_that_are_named_exist() {
  local readme name
  local -i checked=0
  local -a known=({config,src,test}/**/*(D.:t))
  for readme in $READMES; do
    for name in ${(fu)"$(grep -oE '[$~A-Za-z0-9_.*<>/-]+' "$readme")"}; do
      name="${${${${name%.}#./}/#\$TEST_DIR/test}#\$DOTFILES_DIR/}"
      # Scripts, and paths that start at the root of the repository
      [[ "$name" == (*?.(zsh|sh|lua|py)|(.github|config|src|test)/?*) ]] || continue
      # Patterns, files in the home directory, the names that a new file might have, and what
      # the runner writes
      [[ "$name" == (*[\*\<]*|\~*|test/test-results.xml) ]] && continue
      [[ "${name:t}" == (my[_-]*|*.new*) ]] && continue
      checked+=1
      [[ -e "$name" || -f "test/$name" || -f "${readme:h}/$name" ]] && continue
      [[ "$name" != */* ]] && (( ${known[(Ie)$name]} )) && continue
      fail "$readme names $name, which does not exist"
    done
  done
  assert_greater_than $checked 30 "the names should be found"
}

test_runner_commands_work() {
  local line output word help="$(zsh test/runner.zsh --help)"
  local -a words
  local -i checked=0
  for line in ${(f)"$(code_lines $READMES \
    | grep -E '^ *([A-Z_]+=[^ ]* )*\./test/runner\.zsh( |$)')"}; do
    words=("${(@Q)${(Z:C:)line}}") # without the comment
    # Variables in front of the command
    while [[ "$words[1]" == [A-Z]*=* ]]; do
      word="${words[1]%%=*}"
      print -r -- "$help" | grep -qwF -- "$word" \
        || fail "$line: the runner does not know $word"
      shift words
    done
    shift words
    checked+=1
    output="$(selection "${words[@]}")"
    [[ "$output" == "No tests to run"* ]] || fail "$line: ${output%%$'\n'*}"
  done
  assert_greater_than $checked 10 "the commands should be found"
}

test_readmes_list_what_is_in_their_directory() {
  local name
  local -a listed actual
  for name in fixtures functional integration smoke; do
    listed=(${(f)"$(listed_files "test/$name/README.md")"})
    actual=("test/$name"/*(N.:t))
    actual=("${(@)actual:#README.md}")
    assert_equals "${(oj: :)listed}" "${(oj: :)actual}" "files in test/$name/README.md"
  done
  listed=(${(f)"$(listed_files test/unit/README.md)"})
  actual=(test/unit/*(N/:t))
  assert_equals "${(oj: :)listed}" "${(oj: :)actual}" "directories in test/unit/README.md"
}

# A sample that no test opens can lose what makes it useful, and nobody notices.
test_every_fixture_is_used_by_a_test() {
  local word
  local -a files=(test/fixtures/*(N.)) used
  files=("${(@)files:#*/README.md}")
  assert_greater_than "${#files}" 0 "the fixtures should be found"
  # Paths in the code of the tests. The shell expands the braces and patterns in them.
  for word in ${(f)"$(grep -hvE '^ *#' test/**/*.zsh \
    | grep -oE '\$\{?(TEST_DIR\}?"?|DOTFILES_DIR\}?"?/test)/fixtures/[A-Za-z0-9_.*{},-]+')"}; do
    eval "used+=(test/fixtures/${word##*/}(N))"
  done
  assert_empty "${(j: :)${(@)files:|used}}" "fixtures that no test uses"
}

# The helpers remove the temporary directory that they make for a file that is started directly,
# but not one that the file makes itself before it loads them.
test_no_test_makes_a_temporary_directory_that_stays() {
  assert_empty "$(grep -nE 'TEST_TMP_DIR:?[-=]\$\(mktemp' test/**/*.(zsh|sh)(N.))"
}

# A test runs `defaults` only through a script under test that gets a stand-in for it. Only a
# word in the place of a command counts, so that a check may name what it looks for.
test_no_test_changes_macos_settings() {
  local -r changes='(^|[;&|(!]|\<(then|else|do)\>)[[:space:]]*defaults[[:space:]]+(write|delete)'
  assert_empty "$(grep -nE "$changes" test/**/*.(zsh|sh)(N.))"
}

run_test_functions
run_tests
