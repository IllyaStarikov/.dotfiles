#!/usr/bin/env zsh
# Self-tests for test/functional/optional_plugin_test.zsh, the one test that needs the
# network.
#
# It runs here against a small Neovim configuration whose plugins are local git
# repositories, with recorders in place of the tools that a plugin build would start.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

describe "The test that downloads the Neovim plugins"

readonly INSTALLED_LAZY="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/lazy/lazy.nvim"
readonly WORK="$(mktemp -d "$TEST_TMP_DIR/download.XXXXXX")"
readonly FIXTURE="$WORK/repo"
readonly LOCK="$FIXTURE/src/neovim/lazy-lock.json"
readonly STARTED="$WORK/started"
OUT=""
RC=0

mkdir -p "$FIXTURE/test/functional" "$FIXTURE/src/neovim" "$WORK/bin"
cp "$TEST_DIR/functional/optional_plugin_test.zsh" "$FIXTURE/test/functional/"
cp -R "$TEST_DIR/lib" "$FIXTURE/test/lib"
cp -R "$DOTFILES_DIR/src/lib" "$FIXTURE/src/lib"
print '{}' >"$LOCK"

# Usage: recorder <directory> <command>...
# Commands that only write down that they were started.
recorder() {
  local name
  mkdir -p "$1"
  for name in "${@:2}"; do
    stand_in "$1/$name" <<<"echo $name \"\$@\" >>${(q)STARTED}"
  done
}

# Usage: run_download [NAME=value]... Sets OUT and RC.
run_download() {
  rm -rf "$WORK/tmp" "$STARTED"
  mkdir -p "$WORK/tmp" "$WORK/home"
  : >"$STARTED"
  OUT="$(env -i PATH="$WORK/bin:$PATH" HOME="$WORK/home" TEST_TMP_DIR="$WORK/tmp" \
    DOTFILES_DIR="$FIXTURE" GIT_CONFIG_GLOBAL="$WORK/gitconfig" "$@" \
    zsh "$FIXTURE/test/functional/optional_plugin_test.zsh" 2>&1 </dev/null)"
  RC=$?
}

test_is_skipped_unless_asked_for() {
  local setting
  recorder "$WORK/recorders" nvim git
  for setting in TERM=dumb NETWORK_TESTS= NETWORK_TESTS=0 CI=true; do
    run_download "PATH=$WORK/recorders:$PATH" "$setting"
    assert_equals "$RC" 77 "$setting"
    assert_equals "$(<$STARTED)" "" "$setting starts nothing"
    assert_contains "$OUT" "NETWORK_TESTS=1" "$setting: the reason says how to run it"
  done
}

# Usage: check_removed <exit status> <what happens>
# The recorded command line names the directory that the test made for itself.
check_removed() {
  assert_equals "$RC" "$1" "$2: $OUT"
  assert_contains "$(<$STARTED)" "$WORK/own/" "$2: it uses a directory of its own"
  assert_equals "$(print -rl -- "$WORK"/own/*(ND))" "" "$2: that directory is removed"
}

test_removes_the_clones_when_it_is_started_without_the_runner() {
  local signal bin="$WORK/no-plugins" lock_before="$(<$LOCK)"
  local -a direct=("PATH=$bin:$PATH" TEST_TMP_DIR= "TMPDIR=$WORK/own")
  mkdir -p "$WORK/own"
  recorder "$bin" nvim git
  print '  "one.nvim": { "branch": "main", "commit": "1234567" }' >"$LOCK"

  run_download "${direct[@]}" NETWORK_TESTS=1
  check_removed 1 "a failed download"

  run_download "${direct[@]}"
  assert_equals "$RC" 77 "skipped"
  assert_equals "$(print -rl -- "$WORK"/own/*(ND))" "" "skipped: nothing is left"

  for signal in INT TERM; do
    stand_in "$bin/nvim" <<<"echo nvim \"\$@\" >>${(q)STARTED}; kill -$signal \$PPID"
    run_download "${direct[@]}" NETWORK_TESTS=1
    check_removed $((128 + $(kill -l $signal))) "SIG$signal"
  done

  # The runner removes its directories itself, and keeps that of a failed test.
  recorder "$bin" nvim
  run_download "PATH=$bin:$PATH" NETWORK_TESTS=1
  assert_equals "$RC" 1 "with a directory from the runner"
  assert_file_exists "$WORK/tmp/plugins/clone.log" "a directory from the runner stays"
  print -r -- "$lock_before" >"$LOCK"
}

# Usage: make_repo <owner/name> <branch> <file>...
# Create a repository with one commit for each file, and print the first commit.
make_repo() {
  local dir="$WORK/github/$1.git" file
  mkdir -p "$dir"
  git -C "$dir" init -q -b "$2"
  for file in "${@:3}"; do
    mkdir -p "$dir/${file:h}"
    [[ -e "$dir/$file" ]] || print -r -- "-- $file" >"$dir/$file"
    git -C "$dir" add -A
    git -C "$dir" commit -q -m "$file"
  done
  git -C "$dir" rev-list --max-parents=0 HEAD
}

# A configuration that would start cargo, npm, make and curl if it were loaded or built.
make_fixture() {
  export GIT_CONFIG_GLOBAL="$WORK/gitconfig"
  export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com
  export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com
  print -r -- "[url \"$WORK/github/\"]
  insteadOf = https://github.com/" >"$GIT_CONFIG_GLOBAL"

  local lazy_dir="$WORK/github/folke/lazy.nvim.git" name
  local -A pin
  mkdir -p "$lazy_dir"
  cp -R "$INSTALLED_LAZY/lua" "$INSTALLED_LAZY/doc" "$lazy_dir/"
  pin[lazy.nvim]="$(make_repo folke/lazy.nvim stable lua/lazy/init.lua NEWS.md)"
  pin[one.nvim]="$(make_repo example/one.nvim main lua/one.lua lua/newer.lua)"
  pin[two.nvim]="$(make_repo example/two.nvim main lua/two.lua lua/newer.lua)"
  pin[three.nvim]="$(make_repo example/three.nvim trunk lua/three.lua)"
  mkdir -p "$WORK/github/example/four.nvim.git"
  print 'vim.fn.system({ "npm", "install" })' >"$WORK/github/example/four.nvim.git/build.lua"
  pin[four.nvim]="$(make_repo example/four.nvim main build.lua lua/newer.lua)"

  {
    print '{'
    for name in ${(ko)pin}; do
      print -r -- "  \"$name\": { \"branch\": \"main\", \"commit\": \"$pin[$name]\" },"
    done | sed '$s/,$//'
    print '}'
  } >"$LOCK"

  cat >"$FIXTURE/src/neovim/plugins.lua" <<'LUA'
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not vim.uv.fs_stat(lazypath) then
  local url = "https://github.com/folke/lazy.nvim.git"
  vim.fn.system({ "git", "clone", "--branch=stable", url, lazypath })
end
vim.opt.runtimepath:prepend(lazypath)

local function install_tools()
  vim.fn.system({ "npm", "install" })
end
require("lazy").setup({
  { "example/one.nvim", build = "cargo build --release", lazy = false, init = install_tools },
  { "example/two.nvim", dependencies = { "example/three.nvim" }, build = install_tools },
  { "example/two.nvim", opts = {}, build = { "make", ":lua vim.fn.system('curl')" } },
  { { "example/four.nvim", cond = false, lazy = false, config = install_tools } },
}, { install = { missing = vim.env.CI ~= "true" } })
LUA
  cat >"$FIXTURE/src/neovim/init.lua" <<'LUA'
package.path = vim.fn.stdpath("config") .. "/?.lua;" .. package.path
vim.fn.system({ "npm", "init" })
require("plugins")
LUA

  recorder "$WORK/bin" cargo npm node make curl
}

test_clones_the_pinned_commits_and_starts_no_build() {
  local tool lock_before setting
  for tool in nvim git; do
    command -v $tool >/dev/null || { skip "$tool is not installed"; return 77; }
  done
  [[ -d "$INSTALLED_LAZY/lua" ]] || { skip "lazy.nvim is not installed"; return 77; }
  make_fixture
  lock_before="$(<$LOCK)"

  for setting in TERM=dumb CI=true; do
    run_download NETWORK_TESTS=1 "$setting"
    assert_equals "$RC" 0 "$setting: $OUT"
    assert_equals "$(<$STARTED)" "" "$setting: a build tool was started"
    assert_equals "$(<$LOCK)" "$lock_before" "$setting: the lock file of the repo"
  done

  # The checks in it can fail.
  sed -i.bak "s/\(\"two.nvim\".*\"commit\": \"\)[0-9a-f]*/\1$(printf '%040d' 1)/" "$LOCK"
  run_download NETWORK_TESTS=1
  assert_not_equals "$RC" 0 "a commit that does not exist"
  assert_contains "$OUT" "two.nvim" "the message names the plugin"

  sed '/"three.nvim"/d' "$LOCK.bak" >"$LOCK"
  run_download NETWORK_TESTS=1
  assert_not_equals "$RC" 0 "a plugin without a pin"
  assert_contains "$OUT" "three.nvim" "the message names the plugin"

  cp "$LOCK.bak" "$LOCK"
  mv "$WORK/github/example/one.nvim.git" "$WORK/github/example/moved.git"
  run_download NETWORK_TESTS=1
  assert_not_equals "$RC" 0 "a repository that is gone"
  assert_contains "$OUT" "one.nvim" "the message names the plugin"

  print '{}' >"$LOCK"
  run_download NETWORK_TESTS=1
  assert_not_equals "$RC" 0 "an empty lock file"
}

run_test_functions
run_tests
exit $(( FAILED > 0 ))
