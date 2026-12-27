#!/usr/bin/env zsh
# Test: the completion system, its styles and the plugins that zshrc asks for.
#
# zsh_startup_test.zsh checks when the completion dump is refreshed. What Tab offers
# after `theme` and the other scripts is in theme_completion_test.zsh and
# unit/scripts/script_completions_test.zsh.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/zsh_sandbox.zsh"

describe "Zsh completion"

test_our_completions_are_registered() {
  # "<command> <function>" for each command on the first line of each file. What
  # follows an option such as -p is a pattern, which zsh keeps elsewhere.
  local -a files=("$DOTFILES_DIR"/src/zsh/completions/_*(N)) expected=() header
  local file name output
  for file in "${files[@]}"; do
    header=(${=${(f)"$(<"$file")"}[1]})
    assert_equals "${header[1]}" "#compdef" "first line of ${file:t}"
    for name in "${(@)header[2,-1]}"; do
      [[ "$name" == -* ]] && break
      expected+=("$name ${file:t}")
    done
  done
  assert_contains "${(F)expected}" "theme _theme" || return

  new_sandbox completion_registered
  # autoload +X reads the function's file, which fails when it does not parse.
  output="$(sandbox_zsh -ic '
    for name in "$@"; do
      autoload +X $_comps[$name] && print -r -- "RESULT $name $_comps[$name]"
    done' zsh "${(@)expected%% *}")"
  for name in "${expected[@]}"; do
    assert_contains "$output" "RESULT $name"
  done
}

test_bash_completions_can_register() {
  new_sandbox completion_bash
  assert_contains "$(sandbox_zsh -ic '
    complete -W "one two" zztool && print -r -- "RESULT $_comps[zztool]"')" \
    "RESULT _bash_complete"
}

test_completion_styles() {
  new_sandbox completion_styles
  local output
  output="$(sandbox_zsh -ic '
    for style in menu use-cache cache-path rehash matcher-list; do
      zstyle -g value ":completion:*" $style && print -r -- "RESULT $style $value"
    done')"
  # The first four come from completion-fix.zsh, the last one from zshrc.
  assert_contains "$output" "RESULT menu select"
  assert_contains "$output" "RESULT use-cache on"
  assert_contains "$output" "RESULT cache-path $SANDBOX/.cache/zsh/completions"
  assert_contains "$output" "RESULT rehash true"
  assert_contains "$output" "RESULT matcher-list m:{a-z}={A-Z}"
}

test_scripts_do_not_load_the_completion_system() {
  new_sandbox completion_script
  local probe='print -r -- "${+functions[compdef]} ${+functions[zinit]}"'
  assert_equals "$(sandbox_zsh -c "$probe")" "0 0"
}

# Stands in for zinit: records the calls and whether compinit ran before them.
make_zinit_stub() {
  mkdir -p "$1"
  cat >"$1/zinit.zsh" <<'STUB'
zinit() { print -r -- "zinit $* [compinit=${+_comps}]" >>"$STUB_LOG" }
zicdreplay() { print -r -- "zicdreplay [compinit=${+_comps}]" >>"$STUB_LOG" }
STUB
}

test_plugins_are_requested_in_order() {
  new_sandbox completion_plugins
  make_zinit_stub "$SANDBOX/.local/share/zinit/zinit.git"
  mkdir -p "$SANDBOX/.local/share/zinit/plugins/zsh-users---zsh-completions"
  sandbox_zsh -ic : >/dev/null
  assert_empty "$(sandbox_errors)"

  local -a calls=("${(@M)${(@f)$(<"$SANDBOX/log")}:#zi*}")
  # The completions must be in fpath before compinit. The rest waits for the prompt.
  assert_equals "${(F)calls}" 'zinit ice blockf [compinit=0]
zinit light zsh-users/zsh-completions [compinit=0]
zicdreplay [compinit=1]
zinit wait lucid for zdharma-continuum/fast-syntax-highlighting [compinit=1]
zinit wait lucid atload!_zsh_autosuggest_start for zsh-users/zsh-autosuggestions [compinit=1]
zinit ice wait0 lucid [compinit=1]
zinit light agkozak/zsh-z [compinit=1]'
}

test_no_plugin_is_downloaded_when_that_is_turned_off() {
  new_sandbox completion_no_download
  # The zinit of another home, inherited from the shell that started this one.
  local zinit="$SANDBOX/other/zinit.git"
  make_zinit_stub "$zinit"
  # The sandbox sets DOTFILES_SKIP_ZINIT_INSTALL and has no plugins.
  local -a SANDBOX_ENV=(ZINIT_HOME="$zinit")
  assert_contains "$(sandbox_zsh -f -c 'source "$HOME/.zshrc"; print "RESULT $ZINIT_HOME"')" \
    "RESULT $zinit"
  assert_empty "$(<"$SANDBOX/stderr")"
  assert_empty "$(<"$SANDBOX/log")" "zinit would clone these plugins"
}

# --- The first start on a new machine ---------------------------------------

# Prepare a sandbox where zshrc may install zinit, with a git that makes a local one.
# Sets DATA, the directory of zinit. Extra zsh code runs before git clones.
# Usage: new_zinit_sandbox <name> [code]
new_zinit_sandbox() {
  new_sandbox "$1"
  DATA="$SANDBOX/.local/share/zinit"
  make_zinit_stub "$SANDBOX/upstream"
  # Like the real one, it does not clone into a directory that has something in it.
  make_stub "$STUBS/git" "${2:-}"'
    [[ "$1" == clone ]] || exit 0
    contents=("$argv[-1]"/*(ND))
    (( $#contents )) && exit 128
    mkdir -p "$argv[-1]" && cp "$HOME/upstream/zinit.zsh" "$argv[-1]"'
}

# Start a shell that installs zinit when it is missing.
start_installing_zsh() {
  local -a SANDBOX_ENV=(DOTFILES_SKIP_ZINIT_INSTALL=)
  sandbox_zsh -ic : >/dev/null
}

clones() {
  grep -c '^git clone' "$SANDBOX/log"
  return 0
}

test_first_shell_installs_zinit() {
  new_zinit_sandbox zinit_new
  start_installing_zsh
  assert_file_contains "$SANDBOX/log" "^zinit light zsh-users/zsh-completions"
  start_installing_zsh
  assert_equals "$(clones)" 1 "the second shell installed zinit again"
  assert_equals "$(ls -A "$DATA")" zinit.git
}

test_incomplete_zinit_is_replaced() {
  new_zinit_sandbox zinit_incomplete
  # What an interrupted clone leaves behind: a directory without zinit.zsh.
  mkdir -p "$DATA/zinit.git/.git"
  start_installing_zsh
  assert_file_contains "$SANDBOX/log" "^zinit light zsh-users/zsh-completions"
  assert_file_exists "$DATA/zinit.git/zinit.zsh"
  local -a kept=("$DATA"/zinit.git.incomplete.*/.git(N))
  assert_equals "${#kept}" 1 "the old directory was deleted"
}

test_failed_zinit_install_changes_nothing() {
  new_zinit_sandbox zinit_offline 'exit 128;'
  mkdir -p "$DATA/zinit.git/.git"
  start_installing_zsh
  assert_equals "$(clones)" 1
  assert_empty "$(sandbox_errors)"
  local -a entries=("$DATA"/**/*(ND))
  entries=("${(@)entries#$DATA/}")
  assert_equals "$entries" "zinit.git zinit.git/.git"
}

test_shells_that_start_together_install_one_zinit() {
  # Another shell completes its installation while this one is still cloning.
  new_zinit_sandbox zinit_race '
    installed="$HOME/.local/share/zinit/zinit.git"
    mkdir -p "$installed"
    print -r -- "source \$HOME/upstream/zinit.zsh; zinit from-the-other-shell" \
      >"$installed/zinit.zsh"'
  start_installing_zsh
  assert_file_contains "$SANDBOX/log" "^zinit from-the-other-shell"
  assert_equals "$(ls -A "$DATA")" zinit.git
}

# --- Tab --------------------------------------------------------------------

# Press Tab after a command line, in a shell with our zshrc on a terminal of its own.
# Sets OFFERED to the words that zsh shows. Needs a sandbox.
press_tab() {
  setopt local_options extended_glob
  local chunk output=""
  # .zshrc.local is read last. The shell types the line, shows the choices and exits.
  cat >"$SANDBOX/.zshrc.local" <<'LOCAL'
stty rows 100 columns 200
cd ~
zle-line-init() {
  BUFFER="$TAB_LINE" CURSOR=$#TAB_LINE
  zle list-choices
  BUFFER=exit
  zle accept-line
}
zle -N zle-line-init
LOCAL
  # TMOUT ends a shell that waits for input all the same.
  local -a SANDBOX_ENV=(TAB_LINE="$1" TMOUT=30)
  zpty tab sandbox_env "$ZSH_BIN" -i
  while zpty -r tab chunk; do
    output+="$chunk"
  done
  zpty -d tab
  output="${output//$'\e['[0-9;?]#[a-zA-Z]/ }"  # terminal control sequences
  OFFERED=(${=${output//$'\r'/ }})
}

test_tab_after_wifi_debug() {
  zmodload zsh/zpty || { skip "this zsh has no zsh/zpty module"; return; }
  local python
  python="$(python3 -c 'import sys; print(sys.executable)' 2>/dev/null)" ||
    { skip "python3 is not installed"; return; }
  local -a OFFERED offered documented
  new_sandbox tab_wifi_debug
  documented=($("$python" "$DOTFILES_DIR/src/scripts/wifi-debug" --help |
    sed -nE 's/^  (-h, )?(--[a-z-]+).*/\2/p' | sort))
  assert_contains "$documented" "--help" || return

  press_tab "wifi-debug --"
  offered=(${(ou)${(M)OFFERED:#--[a-z]*}})
  assert_equals "$offered" "$documented"
  press_tab "wifi-debug --lan-only --"
  assert_contains "$OFFERED" "--minutes"
  assert_not_contains "$OFFERED" "--internet-speed" "the two options exclude each other"
  press_tab "wifi-debug "
  assert_not_equals "${OFFERED[(Ie)serve]}" 0 "serve is not offered"
  press_tab "wifi-debug --minutes "
  assert_contains "$OFFERED" "10 30 5 60"
}

run_test_functions
run_tests
