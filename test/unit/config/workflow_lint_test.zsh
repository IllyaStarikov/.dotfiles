#!/usr/bin/env zsh
# Unit tests for .github/workflows/lint.yml
#
# Runs its jobs with fake linters, see test/lib/workflow_sandbox.zsh.

source "${0:A:h:h:h}/lib/test_helpers.zsh"
source "$DOTFILES_DIR/test/lib/workflow_sandbox.zsh"

# Start with a new runner on which the installation of every linter works, and every linter
# accepts everything.
new_lint_runner() {
  local template="${BOX:h}/lint-template"
  [[ -d "$template" ]] || { create_lint_runner && mv "$BOX" "$template"; }
  rm -rf "$BOX"
  cp -R "$template" "$BOX"
}

create_lint_runner() {
  local command
  new_runner
  mkdir -p "$WORKSPACE"/{.github,src/{cortex,scripts,theme},test/{fixtures,lib}}
  cp "$DOTFILES_DIR/test/lib/check_shell_syntax.zsh" "$WORKSPACE/test/lib/"
  print 'a: 1' >"$WORKSPACE/src/x.yml"
  print 'a = 1' >"$WORKSPACE/src/x.toml"
  print '# Title' | tee "$WORKSPACE"/{.github,test/fixtures}/README.md >/dev/null
  print '#  Broken  ' >"$WORKSPACE/test/fixtures/sample.md"
  print 'return {}' >"$WORKSPACE/src/neovim/init.lua"
  print '#!/bin/sh' >"$WORKSPACE/src/scripts/tool"
  commit
  for command in sudo pip npm curl sha256sum unzip gzip tar python shfmt luac stylua ruff taplo \
    markdownlint actionlint shellcheck; do
    fake $command
  done
  real zsh
  if [[ "$YAML_READER" == python3 ]]; then real python3; else fake python3; fi
}

# Print the names of the jobs of lint.yml, but not of the one that sums them up.
lint_jobs() {
  jq -r '.jobs | keys - ["lint-status"] | sort[]' "$(github_json workflows/lint.yml)"
}

test_every_lint_job_fails_on_a_defect() {
  local job defect code
  local -aU covered
  local -a defects=(
    shell "a zsh script" 'print "if true; then" >"$WORKSPACE/src/zsh/zshrc"'
    shell "a bash script" 'print "#!/bin/bash\nif true; then" >"$WORKSPACE/src/scripts/x"'
    shell "a script that shfmt cannot read" 'fake shfmt "exit 1"'
    lua "a syntax error" 'fake luac "exit 1"'
    lua "a badly formatted file" 'fake stylua "exit 1"'
    python "a finding" 'fake ruff "[ \$1 != check ]"'
    python "a badly formatted file" 'fake ruff "[ \$1 != format ]"'
    python "a failed test" 'fake python "exit 1"'
    toml "a badly formatted file" 'fake taplo "exit 1"'
    markdown "a broken rule" 'fake markdownlint "exit 1"'
    workflows "a finding" 'fake actionlint "exit 1"'
    workflows "a finding in a bash script" 'fake shellcheck "exit 1"'
    yaml "a syntax error" '[[ "$YAML_READER" == python3 ]] || fake python3 "exit 1"
      print "a: [" >"$WORKSPACE/src/x.yml"'
    json "a syntax error" 'print "{" >"$WORKSPACE/config/x.json"'
    code-quality "trailing whitespace" 'print "a = 1 " >"$WORKSPACE/src/cortex/x.py"'
    code-quality "a tab" 'print "\treturn" >"$WORKSPACE/src/neovim/x.lua"'
    code-quality "a CRLF line ending" 'print "a\r" >"$WORKSPACE/src/theme/x.conf"'
    code-quality "a git that fails" 'rm -rf "$WORKSPACE/.git"'
  )
  for job defect code in "${defects[@]}"; do
    if (( ! ${covered[(Ie)$job]} )); then
      covered+=("$job")
      new_lint_runner
      run_job lint "$job" Linux
      assert_equals "$RC" 0 "$job, without a defect: $OUT"
    fi
    new_lint_runner
    eval "$code"
    [[ -d "$WORKSPACE/.git" ]] && commit
    run_job lint "$job" Linux
    assert_not_equals "$RC" 0 "$job: $defect"
  done

  assert_equals "${(F)${(@o)covered}}" "$(lint_jobs)" "Every job needs a defect in this test"
}

test_lint_status_follows_every_job() {
  local result
  assert_equals "$(jq -r '.jobs["lint-status"].needs | sort[]' \
    "$(github_json workflows/lint.yml)")" "$(lint_jobs)"

  new_runner
  for result in success failure cancelled skipped; do
    run_step lint lint-status "check lint results" \
      NEEDS='{ "json": { "result": "success" }, "markdown": { "result": "'$result'" } }'
    if [[ $result == success ]]; then
      assert_equals "$RC" 0 "$OUT"
    else
      assert_not_equals "$RC" 0 "a job with the result $result"
    fi
  done
}

test_all_markdown_files_are_linted_but_the_broken_sample() {
  new_lint_runner
  run_job lint markdown Linux
  assert_equals "$RC" 0 "$OUT"
  assert_contains "$(<"$CALLS")" ".github/README.md"
  assert_contains "$(<"$CALLS")" "test/fixtures/README.md"
  assert_not_contains "$(<"$CALLS")" "test/fixtures/sample.md"
}

# With -f, shfmt picks the shell scripts among the files.
test_shfmt_reads_all_shell_scripts_but_the_samples() {
  local -a calls
  new_lint_runner
  print '#!/bin/sh' | tee "$WORKSPACE"/{test/fixtures/sample.sh,"src/setup/two words.sh"} \
    >/dev/null
  commit
  fake shfmt 'case "$1" in
  -f=0) shift; for file; do case "$file" in *.sh | *.zsh) printf "%s\0" "$file" ;; esac; done ;;
esac'
  run_job lint shell Linux
  assert_equals "$RC" 0 "$OUT"
  calls=("${(@f)$(grep '^shfmt ' "$CALLS")}")
  assert_equals "${#calls}" 2 "shfmt -f and shfmt: ${(j:; :)calls}"
  assert_contains "$calls[1]" "src/scripts/tool"
  assert_equals "$calls[2]" "shfmt src/setup/bootstrap.sh src/setup/install.sh \
src/setup/two words.sh test/lib/check_shell_syntax.zsh test/runner.zsh"
}

test_all_lua_files_are_linted_but_the_broken_sample() {
  local linter file calls
  new_lint_runner
  print 'return {}' | tee "$WORKSPACE"/{src/theme,test/lib}/x.lua >/dev/null
  print 'return {' >"$WORKSPACE/test/fixtures/sample.lua"
  commit
  run_job lint lua Linux
  assert_equals "$RC" 0 "$OUT"
  for linter in luac stylua; do
    calls="$(grep "^$linter " "$CALLS")"
    for file in src/neovim/init.lua src/theme/x.lua test/lib/x.lua; do
      assert_contains "$calls" "$file" "$linter"
    done
    assert_not_contains "$calls" "test/fixtures/sample.lua" "$linter"
  done

  # An error in one file does not hide those in the others.
  : >"$CALLS"
  fake luac 'echo "luac: $2:1: unexpected symbol" >&2; exit 1'
  run_job lint lua Linux
  assert_not_equals "$RC" 0
  for file in src/neovim/init.lua src/theme/x.lua test/lib/x.lua; do
    assert_contains "$OUT" "luac: $file:1: unexpected symbol"
  done
}

test_shellcheck_reads_the_bash_scripts_and_no_others() {
  new_lint_runner
  print '#!/usr/bin/env bash' >"$WORKSPACE/src/setup/bash.sh"
  print '#!/usr/bin/env zsh\nprint "\n#!/bin/sh\n"' >"$WORKSPACE/src/setup/zsh.sh"
  # The editor shows it as a shell script, and tmux reads it.
  print '#!/usr/bin/env bash' >"$WORKSPACE/src/theme/tmux.conf"
  commit
  run_job lint workflows Linux
  assert_equals "$RC" 0 "$OUT"
  assert_equals "$(grep '^shellcheck ' "$CALLS")" "shellcheck src/scripts/tool src/setup/bash.sh"
}

test_yaml_file_names_are_not_read_as_code() {
  [[ "$YAML_READER" == python3 ]] || { skip "PyYAML is not installed"; return; }
  local file="a'+str(open('pwned','w'))+'.yml"
  new_lint_runner
  print 'a: 1' >"$WORKSPACE/$file"
  commit
  run_job lint yaml Linux
  assert_equals "$RC" 0 "$OUT"
  [[ ! -e "$WORKSPACE/pwned" ]] || fail "The name of a file was run as code"

  print 'a: 1\nb: [' >"$WORKSPACE/src/x.yml"
  commit
  run_job lint yaml Linux
  assert_not_equals "$RC" 0 "$OUT"
  assert_match "$OUT" 'src/x\.yml", line [23]' "the place is not shown"
}

# It is a clone of another repository, and no check reads it.
test_lint_jobs_do_not_fetch_the_styleguide() {
  local job
  for job in ${(f)"$(lint_jobs)"}; do
    assert_equals "$(uses_of lint $job actions/checkout | jq -r '.submodules // false')" false \
      "$job"
  done
}

test_all_python_files_are_linted_but_the_samples() {
  local call file argument found
  local -a files calls
  git -C "$DOTFILES_DIR" rev-parse HEAD >/dev/null 2>&1 || { skip "not a git checkout"; return; }
  files=("${(@f)$(git -C "$DOTFILES_DIR" ls-files '*.py')}"
    "${(@f)$(git -C "$DOTFILES_DIR" grep -nE '^#!.*python' | sed -n 's/:1:.*//p')}")
  files=("${(@)files:#(doc/assets|test/fixtures)/sample.py}")
  assert_greater_than "${#files}" 10 "python files"

  new_lint_runner
  run_job lint python Linux
  calls=("${(@f)$(grep '^ruff ' "$CALLS")}")
  assert_equals "${#calls}" 2 "ruff check and ruff format: ${(j:; :)calls}"
  for call in "${calls[@]}"; do
    for file in "${files[@]}"; do
      found=0
      for argument in ${=call}; do
        [[ "$file" == "$argument" || "$file" == "$argument"/* ]] && found=1
      done
      (( found )) || fail "$file is not in: $call"
    done
  done
}

test_python_job_has_zsh_before_the_cortex_tests() {
  local installed=0 tested=0
  new_lint_runner
  run_job lint python Linux
  assert_equals "$RC" 0 "$OUT"
  local -a calls=("${(@f)$(<"$CALLS")}")
  installed="${calls[(i)sudo apt-get install *zsh*]}"
  tested="${calls[(i)python -m pytest *]}"
  assert_less_than "$tested" $((${#calls} + 1)) "pytest was not run"
  assert_match "${calls[tested]} " ' -rs ' "the log does not say why a test was skipped"
  assert_less_than "$installed" "$tested" "zsh is not installed before pytest: ${(j:; :)calls}"
}

test_installed_linters_are_pinned() {
  new_lint_runner
  run_step lint python "install ruff" RUFF_VERSION=98.7.6
  run_step lint markdown "install markdownlint" MARKDOWNLINT_CLI_VERSION=98.7.6
  assert_contains "$(<"$CALLS")" "pip install ruff==98.7.6"
  assert_contains "$(<"$CALLS")" "npm install -g markdownlint-cli@98.7.6"
}

run_test_functions
run_tests
