#!/usr/bin/env zsh
# Presses Tab after each script that has a completion file and compares what zsh
# offers with the script's own help: every option in the help has to be offered,
# and nothing else. theme and wifi-debug have tests of their own.

source "${0:A:h:h:h}/lib/test_helpers.zsh"

COMPLETIONS="${DOTFILES_DIR}/src/zsh/completions"
WORK="$(mktemp -d "${TEST_TMP_DIR}/completions.XXXXXX")"
export HOME="${WORK}/home" ZDOTDIR="${WORK}/home" XDG_CACHE_HOME="${WORK}/home/.cache"
export XDG_CONFIG_HOME="${WORK}/home/.config" XDG_STATE_HOME="${WORK}/home/.local/state"
mkdir -p "${HOME}" "${WORK}/files"
touch "${WORK}/files/notes.txt" "${WORK}/files/backup.tar.gz" "${WORK}/files/OLD.ZIP"
setopt extended_glob

if ! zmodload zsh/zpty 2>/dev/null; then
  echo "SKIP: this zsh has no zsh/zpty module"
  exit 77
fi

# A shell that lists the choices for $TAB_LINE as if Tab was pressed, then exits.
cat >"${HOME}/.zshrc" <<'EOF'
stty rows 100 columns 200
TMOUT=10
fpath=("$TAB_FPATH" $fpath)
autoload -Uz compinit && compinit -u -D
alias update='$DOTFILES/src/setup/update.sh'
cd "$TAB_DIR"
zle-line-init() {
  BUFFER="$TAB_LINE" CURSOR=$#TAB_LINE
  zle list-choices
  BUFFER=exit
  zle accept-line
}
zle -N zle-line-init
EOF

# Set $OFFERED to the words that zsh lists after the command line $1.
press_tab() {
  local chunk="" out=""
  zpty script_tab "env -u FPATH TERM=xterm TAB_LINE=${(qq)1} DOTFILES=${(q)DOTFILES_DIR} \
    TAB_FPATH=${(q)COMPLETIONS} TAB_DIR=${(q)WORK}/files zsh -d -i"
  while zpty -r script_tab chunk; do
    out+="${chunk}"
  done
  zpty -d script_tab
  out="${out//$'\e['[0-9;?]#[a-zA-Z]/ }"  # terminal control sequences
  OFFERED=(${=${out//$'\r'/ }})
}

# Print the options that a help text documents, one per line. They stand at the start
# of a line, before two spaces and the description, or in brackets after "Usage:".
documented_options() {
  local line
  while IFS= read -r line; do
    line="${line//$'\e['[0-9;]#m/}"
    if [[ "${line}" == (#i)usage:*\[-* ]]; then
      line="${line//[\[\]|]/ }"
    elif [[ "${line}" == [[:space:]]#(-|[a-z]##, -)* ]]; then
      line="${${line##[[:space:]]#}%%  *}"
    else
      continue
    fi
    print -rl -- ${(M)${=${line//[,=\[]/ }}:#--#[[:alnum:]]*}
  done
}

# Compare the offered options of a command line with the help of the command.
# Usage: assert_offers_the_help <command line> <script> [help arguments...]
assert_offers_the_help() {
  local typed="$1" script="${DOTFILES_DIR}/src/$2" help
  shift 2
  help="$("${script}" "${@:---help}" 2>&1 </dev/null)"
  # Some help texts leave out the option that prints them.
  local -aU documented=(-h --help $(documented_options <<<"${help}")) offered
  assert_contains "${help:l}" "usage" "the help of ${script:t}" || return
  press_tab "${typed} -"
  # The echoed command line ends in a lone dash, and "--" precedes a description.
  offered=(${${(M)OFFERED:#--#[[:alnum:]]*}%%=*})
  assert_equals "${(j: :)${(@o)offered}}" "${(j: :)${(@o)documented}}" "${typed} -<Tab>"
}

test_script_options_match_the_help() {
  local name script
  for name script in \
    fixy scripts/fixy nvim-debug scripts/nvim-debug bugreport scripts/bugreport \
    extract scripts/extract tmux-utils scripts/tmux-utils \
    update.sh setup/update.sh install.sh setup/install.sh \
    symlinks.sh setup/symlinks.sh uninstall.sh setup/uninstall.sh; do
    assert_offers_the_help "${name}" "${script}"
  done
}

test_disp_options_match_the_help() {
  local subcommand
  for subcommand in wake awake sleep off status; do
    assert_offers_the_help "disp ${subcommand}" scripts/disp "${subcommand}" --help
  done
}

test_the_update_alias_completes_like_the_script() {
  press_tab "update --skip"
  local -a skips=(${(oM)OFFERED:#--skip-*})
  assert_equals "${skips}" \
    "--skip-languages --skip-packages --skip-system --skip-tools"
}

test_tmux_utils_offers_every_segment() {
  local usage="$("${DOTFILES_DIR}/src/scripts/tmux-utils" 2>&1)"
  local -a segments=(${(s:|:)${${usage#*\{}%%\}*}})
  assert_greater_than "${#segments}" 1 || return
  press_tab "tmux-utils "
  local segment
  for segment in ${segments}; do
    assert_not_equals "${OFFERED[(Ie)${segment}]}" 0 "${segment} is not offered"
  done
}

test_extract_offers_only_archives() {
  press_tab "extract "
  assert_not_equals "${OFFERED[(Ie)backup.tar.gz]}" 0 "backup.tar.gz is not offered"
  assert_not_equals "${OFFERED[(Ie)OLD.ZIP]}" 0 "OLD.ZIP is not offered"
  assert_equals "${OFFERED[(Ie)notes.txt]}" 0 "notes.txt is no archive"
}

test_option_values() {
  press_tab "bugreport --test="
  assert_contains "${OFFERED}" "large"
  assert_contains "${OFFERED}" "medium"
  press_tab "fixy --type "
  assert_not_equals "${OFFERED[(Ie)python]}" 0 "fixy --type does not offer python"
  press_tab "install.sh "
  assert_not_equals "${OFFERED[(Ie)symlinks]}" 0 "install.sh does not offer symlinks"
}

describe "script completions"
run_test_functions
rm -rf "${WORK}"
run_tests
