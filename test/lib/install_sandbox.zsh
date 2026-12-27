#!/usr/bin/env zsh
# install_sandbox.zsh - Run src/setup scripts without reaching the machine
#
# Each new_sandbox is a private HOME with a copy of the setup code in ~/.dotfiles, and a
# PATH that holds only fake commands and an explicit list of harmless tools. A command that
# is in neither fails with "command not found", so a script under test cannot reach the real
# brew, sudo, defaults or Neovim. Nothing in it links to the checkout under test either: the
# setup writes to files in the repository through the links it makes in HOME.
#
#   source "${0:A:h:h:h}/lib/install_sandbox.zsh"   # also loads test_helpers.zsh
#   new_sandbox                     # sets SANDBOX, SB_HOME, SB_REPO and SB_CALLS
#   fake brew '[ "$1" != list ]'    # /bin/sh body; every call is recorded in SB_CALLS
#   run_install --symlinks          # execute install.sh; sets OUT, OUT_END and RC
#   run_install_on macos --core     # the same, as if on the given system
#   run_install_code macos full 'setup_neovim'   # source it and call parts of it
#   calls                           # print the recorded calls, one per line

(( $+functions[run_tests] )) || source "${${(%):-%x}:A:h}/test_helpers.zsh"

# gzip is for GNU tar, which starts it. The tar of macOS does without.
SANDBOX_TOOLS=(
  awk basename bash cat chmod cmp cp cut date dirname env file find grep gzip head id jq ln ls
  mkdir mktemp mv readlink rm sed sh sha256sum shasum sort tail tar tee touch tr uname unzip
  wc xargs yes zsh
)

# Usage: new_sandbox [tool to leave out]...
new_sandbox() {
  local tool entry pristine="$TEST_TMP_DIR/pristine"
  local -a links=()
  # One copy for all sandboxes of a test file. -L: a source that is itself a link must not
  # become a link to the original.
  if [[ ! -d "$pristine" ]]; then
    mkdir -p "$pristine"
    cp -RL "$DOTFILES_DIR/src" "$DOTFILES_DIR/config" "$pristine/"
    make_recorder
  fi
  SANDBOX="$(mktemp -d "$TEST_TMP_DIR/install.XXXXXX")"
  SB_HOME="$SANDBOX/home"
  SB_REPO="$SB_HOME/.dotfiles"
  SB_CALLS="$SANDBOX/calls"
  mkdir -p "$SB_REPO/src/neovim" "$SANDBOX"/{bin,tools,tmp,zdotdir}
  : >"$SB_CALLS"

  # Every sandbox has its own copy of what the setup scripts run or write to. The rest is
  # only linked to.
  cp -R "$pristine/config" "$SB_REPO/"
  cp -R "$pristine"/src/{setup,lib,git,zsh} "$SB_REPO/src/"
  cp "$pristine/src/neovim/lazy-lock.json" "$SB_REPO/src/neovim/"
  for entry in "$pristine"/src/*(DN); do
    [[ -e "$SB_REPO/src/${entry:t}" ]] || links+=("$entry")
  done
  ln -s "${links[@]}" "$SB_REPO/src/"

  links=()
  for tool in "${SANDBOX_TOOLS[@]}"; do
    (( ${@[(Ie)$tool]} )) && continue
    entry="$(whence -p "$tool")" && links+=("$entry")
  done
  ln -s "${links[@]}" "$SANDBOX/tools/"

  # What every mode of install.sh calls, successful and silent.
  fake hostname 'echo testhost'
  fake sleep
  fake sudo
  fake git
  fake curl 'exit 1'
}

# Write the program that every fake is a link to. It records its name and arguments, then runs
# the file <name>.sh beside the link. macOS checks each new executable file when it is started
# for the first time, which takes a second or more on a busy machine, and a test file makes
# dozens of fakes.
make_recorder() {
  cat >"$TEST_TMP_DIR/recorder" <<'EOF'
#!/bin/sh
# The code under test may have made a link to the fake, under another name.
fake=$0
while [ ! -f "$fake.sh" ] && [ -L "$fake" ]; do
  link=$(/usr/bin/readlink "$fake")
  case $link in
    /*) fake=$link ;;
    *) fake=${fake%/*}/$link ;;
  esac
done
printf '%s\n' "${fake##*/} $*" >>"${fake%/*}/../calls"
. "$fake.sh"
EOF
  chmod +x "$TEST_TMP_DIR/recorder"
}

# Create a command that records its name and arguments, then runs a /bin/sh body. To replace
# it by something else, remove it first: writing to it would write to the program behind it.
# Usage: fake <name> [body]
fake() {
  print -r -- "${2:-exit 0}" >"$SANDBOX/bin/$1.sh"
  ln -sf "$TEST_TMP_DIR/recorder" "$SANDBOX/bin/$1"
}

calls() {
  cat "$SB_CALLS"
}

# Print a command for the body of a fake that "installs" a tool which new_sandbox left out.
installs_tool() {
  print -r -- "ln -sf '$(whence -p "$1")' '$SANDBOX/bin/$1'"
}

# A fake Homebrew with nothing installed.
fake_brew() {
  fake brew 'case "$1" in --prefix) echo /opt/homebrew ;; list) exit 1 ;; esac'
}

# Make install.sh take the sandbox for a work machine.
make_work_machine() {
  mkdir -p "$SB_REPO/.dotfiles.private/bin"
  fake check-machine 'echo work'
  ln -s "$SANDBOX/bin/check-machine" "$SB_REPO/.dotfiles.private/bin/"
}

# Make curl deliver a file, whatever address it is asked for.
# Usage: fake_download <file>
fake_download() {
  fake curl "while [ \$# -gt 1 ]; do
    case \$1 in -o | --output) exec cp '$1' \"\$2\" ;; esac
    shift
  done
  exit 1"
}

sha256_of() {
  (shasum -a 256 "$1" 2>/dev/null || sha256sum "$1") | awk '{print $1}'
}

# Replace the Homebrew lists by one or two packages each: installing all of them is slow.
use_short_package_lists() {
  local lists='{"core": ["git", "coreutils"], "dev": ["go"], "lsp": ["gopls"],
    "formatters": ["shfmt"], "fonts": ["font"], "gui": ["app"], "extras": ["figlet"]}'
  jq --argjson lists "$lists" '.brew = $lists' "$DOTFILES_DIR/config/packages.json" \
    >"$SB_REPO/config/packages.json"
}

# What install.sh wrote to its log files.
install_log() {
  cat "$SB_HOME"/.local/state/dotfiles/setup-*.log
}

# Everything below a directory, with symlink targets, one entry per line.
tree_listing() {
  zmodload -F zsh/stat b:zstat
  local entry
  for entry in "$1"/**/*(DNon); do
    print -r -- "${entry#$1/} $(zstat +link "$entry")"
  done
}

# Run a command in the sandbox's environment. Sets OUT (both streams), OUT_END (its last
# lines, for messages) and RC.
in_sandbox() {
  RC=0
  OUT="$(sandbox_env "$@" </dev/null 2>&1)" || RC=$?
  OUT_END="${(F)${(@f)OUT}[-5,-1]}"
}

# The same, with the streams of the caller.
sandbox_env() {
  (cd "$SB_HOME" && env -i \
    HOME="$SB_HOME" ZDOTDIR="$SANDBOX/zdotdir" TMPDIR="$SANDBOX/tmp" \
    PATH="$SANDBOX/bin:$SANDBOX/tools" SHELL=/bin/zsh USER=tester TERM=dumb \
    DOTFILES_SKIP_THEME_CACHE=1 "$@")
}

run_install() {
  in_sandbox zsh -f "$SB_REPO/src/setup/install.sh" "$@"
}

# Set reply to the command that sources install.sh as if on the given system, then runs code.
# Usage: install_command <macos|apt|dnf|pacman> <code> <install.sh arguments>...
install_command() {
  local ostype=darwin
  if [[ "$1" != macos ]]; then
    ostype=linux-gnu
    fake "${${1/#%apt/apt-get}}"
  fi
  reply=(zsh -f -c "
    OSTYPE=$ostype
    source '$SB_REPO/src/setup/install.sh' \"\$@\"
    $2" install "${@:3}")
}

# Usage: run_install_on <macos|apt|dnf|pacman> <install.sh arguments>...
run_install_on() {
  install_command "$1" main "${@:2}"
  in_sandbox "${reply[@]}"
}

# Usage: run_install_code <macos|apt|dnf|pacman> <full|core|symlinks> <code>
run_install_code() {
  install_command "$1" "detect_system
    $3" "$2"
  in_sandbox "${reply[@]}"
}
