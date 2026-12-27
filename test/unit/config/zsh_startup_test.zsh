#!/usr/bin/env zsh
# Starts real shells with src/zsh/zshenv and src/zsh/zshrc in a private HOME
# and checks what a new shell ends up with: PATH, the ssh agent, cached tool
# setup, completion, key bindings, fzf, the theme functions and `serve`.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"
source "$TEST_DIR/lib/zsh_sandbox.zsh"
zmodload -F zsh/stat b:zstat

# Count the log lines that match a pattern.
logged() {
  grep -c -- "$1" "$SANDBOX/log"
  return 0
}

modified_at() {
  zstat +mtime "$1"
}

# --- PATH -------------------------------------------------------------------

test_zshenv_keeps_the_inherited_path_order() {
  new_sandbox path_order
  local SANDBOX_PATH="/custom/first:$BREW_BIN:/usr/local/bin:$SYSTEM_PATH"
  assert_equals "$(sandbox_zsh -c 'print -r -- $PATH')" "$SANDBOX_PATH"
}

# PATH=/usr/bin:$PATH <script> is how to run a script with the git of the system.
test_zshenv_keeps_one_system_directory_in_front() {
  [[ -d "$BREW_BIN" ]] || { skip "no $BREW_BIN on this machine"; return; }
  new_sandbox path_system_first
  local SANDBOX_PATH="/usr/bin:$BREW_BIN:/usr/local/bin:/bin:/usr/sbin:/sbin"
  assert_equals "$(sandbox_zsh -c 'print -r -- $PATH')" "$SANDBOX_PATH"
}

test_zshenv_puts_personal_directories_before_system_ones() {
  new_sandbox path_bare
  mkdir -p "$SANDBOX/bin" "$SANDBOX/.local/bin"
  local SANDBOX_PATH="$SYSTEM_PATH"
  assert_contains "$(sandbox_zsh -c 'print -r -- $PATH')" \
    "$SANDBOX/bin:$SANDBOX/.local/bin:/usr/bin"
}

test_nested_shells_have_the_same_path() {
  new_sandbox path_nested
  mkdir -p "$SANDBOX/bin" "$SANDBOX/.local/bin"
  make_stub "$SANDBOX/.pyenv/shims/python3" ''
  local -a lines
  lines=("${(@f)$(sandbox_zsh -ic '
    path=($HOME/.pyenv/shims $path)
    print -r -- "RESULT $PATH"
    zsh -c "print -r -- \"RESULT \$PATH\"; zsh -c \"print -r -- \\\"RESULT \\\$PATH\\\"\""
    zsh -c "print -r -- RESULT \$commands[python3]"')}")
  lines=("${(@)${(@M)lines:#RESULT *}#RESULT }")

  assert_equals "${#lines}" 4 || return
  assert_equals "${lines[2]}" "${lines[1]}" "a script has a different PATH than the prompt"
  assert_equals "${lines[3]}" "${lines[1]}" "a nested script has a different PATH"
  assert_equals "${lines[4]}" "$SANDBOX/.pyenv/shims/python3"
  local -a entries=("${(@s.:.)lines[1]}")
  assert_equals "${#${(@u)entries}}" "${#entries}" "PATH has duplicates"
}

test_login_shell_puts_homebrew_before_system_directories() {
  [[ -d "$BREW_BIN" ]] || { skip "no $BREW_BIN on this machine"; return; }
  new_sandbox path_login
  local SANDBOX_PATH="$SYSTEM_PATH"
  local output
  output="$(sandbox_zsh -lic 'print -r -- "RESULT ${path[(Ie)'$BREW_BIN']} ${path[(Ie)/usr/bin]}"
    print -rl -- "FPATH "$^fpath')"
  local -a positions=(${=${(M)${(f)output}:#RESULT *}#RESULT })
  assert_greater_than "${positions[1]}" 0
  assert_less_than "${positions[1]}" "${positions[2]}" "/usr/bin comes before Homebrew"
  if [[ -d /opt/homebrew/share/zsh/site-functions ]]; then
    assert_contains "$output" "FPATH /opt/homebrew/share/zsh/site-functions"
  fi
}

# Only an interactive shell reads zshrc, which repairs the order in the case above.
test_scripts_of_a_login_shell_find_our_directories_first() {
  [[ -d "$BREW_BIN" ]] || { skip "no $BREW_BIN on this machine"; return; }
  new_sandbox path_login_script
  mkdir -p "$SANDBOX/bin" "$SANDBOX/.local/bin"
  local SANDBOX_PATH="$SYSTEM_PATH" directory
  local script="zsh -c ${(qq):-print -r -- \"RESULT \$PATH\"}"
  local -a lines entries
  lines=("${(@f)$(sandbox_zsh -lc "$script; path=(/usr/local/go/bin \$path); $script")}")
  lines=("${(@)${(@M)lines:#RESULT *}#RESULT }")

  assert_equals "${#lines}" 2 || return
  entries=("${(@s.:.)lines[1]}")
  assert_contains "${lines[1]}" ":/usr/bin:"
  for directory in "$BREW_BIN" "$SANDBOX/bin" "$SANDBOX/.local/bin"; do
    assert_contains "${lines[1]}:" "$directory:"
    assert_less_than "${entries[(ie)$directory]}" "${entries[(ie)/usr/bin]}" \
      "/usr/bin comes before $directory"
  done
  # What the login shell itself puts in front, such as a stand-in for a tool, stays there.
  assert_equals "${lines[2]}" "/usr/local/go/bin:${lines[1]}"
}

test_go_tools_are_found_after_all_others() {
  new_sandbox path_go
  local tool
  # zzboth stands for gopls, which Homebrew installs and update.sh builds as well.
  for tool in {go,work,gobin}/bin/{zzgo,zzboth} bin/zzboth; do
    make_stub "$SANDBOX/$tool" ''
  done
  # Which tools a shell finds, and how often the directory of the first is in PATH
  local probe='print -r -- "RESULT $commands[zzgo] $commands[zzboth]" \
    "${#${(@M)path:#${commands[zzgo]:h}}}"'
  # The file for private variables is where a machine would set these.
  local -A variables=(
    go ''
    work "export GOPATH=$SANDBOX/work:$SANDBOX/go"
    gobin "export GOPATH=$SANDBOX/work GOBIN=$SANDBOX/gobin/bin"
  )
  local SANDBOX_PATH="$SYSTEM_PATH" place options expected
  local -a lines
  for place in ${(k)variables}; do
    print -r -- "${variables[$place]}" >"$SANDBOX/.env.zsh"
    expected="$SANDBOX/$place/bin/zzgo $SANDBOX/bin/zzboth 1"
    for options in -c -lic; do
      # A shell, and a script that is started from it
      lines=("${(@f)$(sandbox_zsh $options "$probe; zsh -c ${(q)probe}")}")
      lines=("${(@)${(@M)lines:#*RESULT *}##*RESULT }")
      assert_equals "${(F)lines}" "$expected"$'\n'"$expected" "$place, zsh $options"
    done
  done
}

test_only_the_scripts_are_commands() {
  new_sandbox path_commands
  local name repo="$SANDBOX/.dotfiles"
  # A bare install.sh is meant for the project in the current directory.
  local -a setup=(bootstrap.sh install.sh symlinks.sh uninstall.sh update.sh)
  for name in "${setup[@]}"; do make_stub "$repo/src/setup/$name" ''; done
  make_stub "$repo/src/scripts/fixy" ''
  local output
  output="$(sandbox_zsh -ic '
    for name in "$@"; do print -r -- "RESULT $name ${commands[$name]:-none}"; done' \
    zsh "${setup[@]}" fixy)"
  for name in "${setup[@]}"; do
    assert_contains "$output" "RESULT $name none"
  done
  assert_contains "$output" "RESULT fixy $repo/src/scripts/fixy"
}

# --- ssh agent --------------------------------------------------------------

# Create sockets named one and two. Sets SOCKETS, their directory: a short path,
# because a socket path has a limit of about 100 characters.
new_agent_sockets() {
  zmodload zsh/net/socket
  SOCKETS="$(mktemp -d /tmp/zsh-agent.XXXXXX)" || return
  local name REPLY
  for name in one two; do
    # The file stays a socket after its listener is closed.
    zsocket -l "$SOCKETS/$name" && exec {REPLY}>&-
  done
}

test_agent_variable_stays_unset_without_an_agent() {
  new_sandbox agent_none
  assert_equals "$(sandbox_zsh -c 'print -r -- ${SSH_AUTH_SOCK-unset}')" unset
}

test_agent_link_is_created_in_a_new_home() {
  new_sandbox agent_new_home
  new_agent_sockets || return
  rmdir "$SANDBOX/.ssh"
  local link="$SANDBOX/.ssh/ssh_auth_sock"
  local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/one")
  assert_equals "$(sandbox_zsh -c 'print -r -- $SSH_AUTH_SOCK')" "$link"
  assert_empty "$(<"$SANDBOX/stderr")"
  assert_equals "$(readlink "$link")" "$SOCKETS/one"
  assert_equals "$(printf '%o' $(( $(zstat +mode "$SANDBOX/.ssh") & 8#777 )))" 700
  # A link that is right stays, because ssh may be reading it at this moment.
  local inode="$(zstat -L +inode "$link")"
  sandbox_zsh -ic : >/dev/null
  assert_equals "$(zstat -L +inode "$link")" "$inode" "the next shell made a new link"
  rm -rf "$SOCKETS"
}

test_script_with_its_own_agent_leaves_the_link_alone() {
  new_sandbox agent_script
  new_agent_sockets || return
  local link="$SANDBOX/.ssh/ssh_auth_sock"
  ln -s "$SOCKETS/one" "$link"
  local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/two")
  assert_equals "$(sandbox_zsh -c 'print -r -- $SSH_AUTH_SOCK')" "$SOCKETS/two"
  assert_equals "$(readlink "$link")" "$SOCKETS/one"

  # A new terminal does move it, so that older tmux panes find the new agent.
  assert_contains "$(sandbox_zsh -ic 'print -r -- "RESULT $SSH_AUTH_SOCK"')" "RESULT $link"
  assert_equals "$(readlink "$link")" "$SOCKETS/two"
  rm -rf "$SOCKETS"
}

test_dead_agent_is_replaced_by_a_live_one() {
  new_sandbox agent_dead
  new_agent_sockets || return
  local link="$SANDBOX/.ssh/ssh_auth_sock"
  local probe='print -r -- $SSH_AUTH_SOCK'
  # The shell inherited a dead agent, and the link leads to a live one.
  ln -s "$SOCKETS/one" "$link"
  local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/gone")
  assert_equals "$(sandbox_zsh -c "$probe")" "$link"
  assert_equals "$(readlink "$link")" "$SOCKETS/one"
  # The link leads to a dead agent, and the shell inherited a live one.
  ln -sfn "$SOCKETS/gone" "$link"
  SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/two")
  assert_equals "$(sandbox_zsh -c "$probe")" "$link"
  assert_equals "$(readlink "$link")" "$SOCKETS/two"
  rm -rf "$SOCKETS"
}

# --- Cached tool setup ------------------------------------------------------

test_tool_setup_runs_once_and_again_after_a_week() {
  new_sandbox cache_once
  make_stub "$STUBS/starship" 'print "setopt promptsubst; STUB_LOADED=1"'
  local probe='print -r -- "RESULT ${STUB_LOADED:-0} $options[promptsubst]"'

  assert_contains "$(sandbox_zsh -ic "$probe")" "RESULT 1 on"
  assert_contains "$(sandbox_zsh -ic "$probe")" "RESULT 1 on" "the cached setup was not loaded"
  assert_equals "$(logged '^starship init')" 1 "the second shell did not use the cache"

  local -a cached=("$SANDBOX"/.cache/zsh/starship*(N))
  assert_equals "${#cached}" 1 || return
  # Only the age of the cache may trigger this run, so make the tool older.
  touch -t 202001010000 "$STUBS/starship"
  touch -t 202001020000 "${cached[1]}"
  assert_contains "$(sandbox_zsh -ic "$probe")" "RESULT 1 on"
  assert_equals "$(logged '^starship init')" 2 "an old cache file was not refreshed"
  sandbox_zsh -ic : >/dev/null
  assert_equals "$(logged '^starship init')" 2 "the refreshed cache file was not used"
}

test_tool_upgrade_replaces_the_cached_setup() {
  new_sandbox cache_upgrade
  make_stub "$SANDBOX/Cellar/starship/1.0/starship" 'print "STUB_VERSION=1"'
  make_stub "$SANDBOX/Cellar/starship/2.0/starship" 'print "STUB_VERSION=2"'
  # Packages keep their build date, so an upgrade can look older than the cache.
  touch -t 202001010000 "$SANDBOX"/Cellar/starship/*/starship

  local version
  for version in 1 2; do
    ln -sfn "$SANDBOX/Cellar/starship/$version.0/starship" "$STUBS/starship"
    assert_contains "$(sandbox_zsh -ic 'print -r -- "RESULT $STUB_VERSION"')" "RESULT $version"
  done
}

test_failed_tool_setup_is_not_cached() {
  new_sandbox cache_failure
  make_stub "$STUBS/starship" 'print "STUB_LOADED=1"; exit 1'
  assert_contains "$(sandbox_zsh -ic 'print -r -- "RESULT ${STUB_LOADED:-0}"')" "RESULT 0"
  local -a cached=("$SANDBOX"/.cache/zsh/starship*(N))
  assert_equals "${#cached}" 0 "partial output was left in the cache"
}

test_pyenv_does_not_rehash_at_startup() {
  new_sandbox pyenv
  make_stub "$STUBS/pyenv" '
    [[ "$1" == init ]] || exit 0
    print "export PATH=\"\$PYENV_ROOT/shims:\$PATH\"; STUB_LOADED=1"
    [[ " $* " == *" --no-rehash "* ]] || print "command pyenv rehash"'
  # What a shell that did not pass --no-rehash left in the cache.
  mkdir -p "$SANDBOX/.cache/zsh"
  print "command pyenv rehash" >"$SANDBOX/.cache/zsh/pyenv_${${STUBS#/}//\//_}_pyenv.zsh"

  local output
  output="$(sandbox_zsh -ic '
    print -r -- "RESULT ${STUB_LOADED:-0} ${path[(Ie)$HOME/.pyenv/shims]}"')"
  assert_match "$output" 'RESULT 1 [1-9]'
  assert_equals "$(logged '^pyenv rehash')" 0 "pyenv rehash ran at startup"
}

test_each_shell_gets_its_own_fnm_directory() {
  new_sandbox fnm
  make_stub "$STUBS/fnm" 'print "export FNM_MULTISHELL_PATH=/fnm_multishells/$$"'
  local first second
  first="$(sandbox_zsh -ic 'print -r -- "RESULT $FNM_MULTISHELL_PATH"')"
  second="$(sandbox_zsh -ic 'print -r -- "RESULT $FNM_MULTISHELL_PATH"')"
  assert_contains "$first" "RESULT /fnm_multishells/"
  assert_contains "$second" "RESULT /fnm_multishells/"
  assert_not_equals "$second" "$first" "two shells share one node version"
}

test_nested_and_reloaded_shells_have_one_fnm_directory() {
  new_sandbox fnm_nested
  make_stub "$STUBS/fnm" '
    print "export PATH=\"/fnm_multishells/$$/bin:\$PATH\""
    print "export FNM_MULTISHELL_PATH=/fnm_multishells/$$"'
  # A terminal may pass on an old PATH without the variable that goes with it.
  local SANDBOX_PATH="$STUBS:/fnm_multishells/old/bin:$BREW_BIN:/usr/local/bin:$SYSTEM_PATH"
  local probe='print -rl -- "OWN $FNM_MULTISHELL_PATH/bin" "SIZES $#path $#fpath" \
    "IN_PATH ${(j: :)${(@M)path:#*fnm_multishells*}}"'
  local output
  output="$(sandbox_zsh -ic "$probe; source ~/.zshrc; $probe; zsh -ic ${(q)probe}")"
  local -a own in_path sizes
  own=(${${(M)${(f)output}:#*OWN *}##*OWN })
  in_path=(${${(M)${(f)output}:#IN_PATH *}#IN_PATH })
  sizes=("${(@)${(@M)${(@f)output}:#SIZES *}#SIZES }")

  # The first shell, the same one after a reload, and one started from it
  assert_equals "${#${(@u)own}}" 3 "each needs a directory of its own" || return
  assert_equals "${(j: :)in_path}" "${(j: :)own}" "PATH has the directory of another shell"
  assert_equals "${sizes[2]}" "${sizes[1]}" "a reload changed the size of PATH or fpath"
}

# --- Prompt -----------------------------------------------------------------

test_drawing_the_prompt_starts_starship_once() {
  new_sandbox prompt
  # Like the real one, which sets commands that run whenever the prompt is drawn.
  cat >"$SANDBOX/init.zsh" <<'INIT'
setopt promptsubst
PROMPT='$(starship prompt)'
RPROMPT='$(starship prompt --right)'
INIT
  make_stub "$STUBS/starship" '
    if [[ "$1" == init ]]; then cat "$HOME/init.zsh"; else print -r -- "<$*>"; fi'
  assert_contains "$(sandbox_zsh -ic 'print -rP -- "RESULT $PROMPT$RPROMPT"')" "RESULT <prompt>"
  assert_equals "$(logged '^starship prompt$')" 1 "the prompt of starship is gone"
  assert_equals "$(logged '^starship prompt --right')" 0 "a program ran for an empty right prompt"
}

test_no_theme_has_a_right_prompt() {
  (( ${+commands[starship]} )) || { skip "starship is not installed"; return; }
  # zshrc does not ask starship for one.
  local -a configs=("$DOTFILES_DIR"/src/theme/*/*/starship.toml(N)) SANDBOX_ENV
  local config
  assert_greater_than "${#configs}" 0 || return
  new_sandbox prompt_right
  for config in "$DOTFILES_DIR/src/theme/templates/starship.toml" "${configs[@]}"; do
    SANDBOX_ENV=(STARSHIP_CONFIG="$config")
    assert_empty "$(sandbox_env "${commands[starship]}" prompt --right)" \
      "${config#$DOTFILES_DIR/}"
  done
}

# --- Completion -------------------------------------------------------------

test_zshenv_turns_off_the_global_compinit() {
  new_sandbox global_compinit
  # Ubuntu's /etc/zsh/zshrc reads this, and runs before ~/.zshrc.
  assert_equals "$(sandbox_zsh -c 'print -r -- $skip_global_compinit')" 1
}

test_custom_completions_load_in_a_fresh_terminal() {
  new_sandbox completions
  local output
  output="$(sandbox_zsh -ic 'autoload +X _theme _disp _wifi-debug && print "RESULT loaded"
    print -rl -- "FPATH "$^fpath')"
  assert_contains "$output" "RESULT loaded"
  assert_contains "$output" "FPATH $SANDBOX/.dotfiles/src/zsh/completions"
  assert_not_contains "$output" "FPATH /src/"
}

test_completion_dump_is_refreshed_once_a_day() {
  new_sandbox compdump
  local dump="$SANDBOX/.zcompdump" completions="$SANDBOX/.dotfiles/src/zsh/completions"
  local probe='print -r -- "RESULT ${_comps[theme]:-none} ${_comps[zznew]:-none}"'

  assert_contains "$(sandbox_zsh -ic "$probe")" "RESULT _theme none"
  assert_file_exists "$dump" || return

  print -l '#compdef zznew' ':' >"$completions/_zznew"
  assert_contains "$(sandbox_zsh -ic "$probe")" "RESULT _theme none" "a fresh dump was rebuilt"

  touch -t 202001010000 "$dump"
  assert_contains "$(sandbox_zsh -ic "$probe")" "RESULT _theme _zznew" \
    "an old dump hides a new completion"

  # Nothing changed since, but the check must still count as done for today.
  touch -t 202001010000 "$dump"
  sandbox_zsh -ic : >/dev/null
  assert_greater_than "$(modified_at "$dump")" "$(( $(date +%s) - 3600 ))" \
    "every later shell would repeat the full check"
}

test_broken_completion_link_prints_nothing() {
  new_sandbox compdump_broken_link
  ln -s /nonexistent/_zzgone "$SANDBOX/.dotfiles/src/zsh/completions/_zzgone"
  sandbox_zsh -ic : >/dev/null
  assert_file_exists "$SANDBOX/.zcompdump"
  assert_not_contains "$(<"$SANDBOX/stderr")" "_zzgone"
}

# compinit takes a directory that every user can write to out of fpath, because its files
# could replace any function. Only the daily check looks for one.
test_directory_that_others_can_write_to_stays_out_of_fpath() {
  new_sandbox compdump_insecure
  local completions="$SANDBOX/.dotfiles/src/zsh/completions" output
  local probe='print -r -- "RESULT ${fpath[(Ie)$HOME/.dotfiles/src/zsh/completions]}" \
    "${_comps[theme]:-none}"'
  local -a results
  chmod 777 "$completions"
  # The shell that makes the check, the same one after a reload, and one that uses its dump
  output="$(sandbox_zsh -ic "$probe; source ~/.zshrc; $probe"; sandbox_zsh -ic "$probe")"
  results=("${(@)${(@M)${(@f)output}:#*RESULT *}##*RESULT }")
  assert_equals "${(j:, :)results}" "0 none, 0 none, 0 none"

  # The next check finds that the directory is in order.
  chmod 755 "$completions"
  touch -t 202001010000 "$SANDBOX/.zcompdump"
  output="$(sandbox_zsh -ic "$probe"; sandbox_zsh -ic "$probe")"
  results=("${(@)${(@M)${(@f)output}:#*RESULT *}##*RESULT }")
  assert_equals "${(j:, :)results}" "1 _theme, 1 _theme" "the directory is still left out"
}

# --- Key bindings -----------------------------------------------------------

test_editing_keys_work_in_both_vi_modes() {
  new_sandbox keys
  # Escape sequences that terminals and tmux send, and what they must do.
  local -a both=(
    '^[[3~ delete-char'
    '^[[H beginning-of-line' '^[OH beginning-of-line' '^[[1~ beginning-of-line'
    '^[[F end-of-line' '^[OF end-of-line' '^[[4~ end-of-line'
    '^[[1;3D backward-word' '^[[1;5D backward-word'
    '^[[1;3C forward-word' '^[[1;5C forward-word'
  )
  local -a insert=(
    '^[b backward-word' '^[f forward-word' '^[^? backward-kill-word' '^[d kill-word'
    '^P up-line-or-history' '^N down-line-or-history'
  )
  local -a expected=("viins "$^both "vicmd "$^both "viins "$^insert)
  local output
  output="$(sandbox_zsh -ic '
    for entry in "$@"; do
      binding=(${=entry})
      print -r -- "RESULT $binding[1] $(bindkey -M $binding[1] $binding[2])"
    done' zsh "${expected[@]}")"
  output="$(print -r -- "$output" | sed -n 's/^RESULT //p')"
  assert_equals "${output//\"/}" "${(F)expected}"
}

# --- fzf and themes ---------------------------------------------------------

# Print the variables that tell fzf how to list files and directories, and the
# alias that goes with them.
readonly FZF_PROBE='print -rl -- "RESULT default $FZF_DEFAULT_COMMAND" \
  "RESULT files $FZF_CTRL_T_COMMAND" "RESULT dirs $FZF_ALT_C_COMMAND" \
  "RESULT alias $aliases[find-file]"'

test_fzf_lists_files_with_fd() {
  new_sandbox fzf_fd
  make_stub "$STUBS/fd" ''
  make_stub "$STUBS/fzf" 'print ":"'
  local output
  output="$(sandbox_zsh -ic "$FZF_PROBE")"
  assert_contains "$output" "RESULT default fd --type f --hidden --exclude .git"
  assert_contains "$output" "RESULT files fd --type f --hidden --exclude .git"
  assert_contains "$output" "RESULT dirs fd --type d --hidden --exclude .git"
  assert_contains "$output" "RESULT alias fd"
  # Each start of a program delays the first prompt.
  assert_equals "$(logged '^fd ')" 1 "starts of fd"
}

# Programs start interactive shells without a terminal, for example to read the aliases.
test_fzf_loads_only_with_a_line_editor() {
  (( ${+commands[perl]} )) || { skip "perl is not installed"; return; }
  new_sandbox fzf_terminal
  # The real one does this at the end, to restore the options of the shell.
  make_stub "$STUBS/fzf" \
    'print -r -- "STUB_LOADED=1; eval \"options=(\${(j: :)\${(@kv)options}})\""'
  local probe='print -r -- "RESULT ${STUB_LOADED:-0} $options[zle]"' output

  # A session of its own has no terminal, whether the tests were started from one or not.
  output="$(sandbox_env perl -MPOSIX -e 'POSIX::setsid() > 0 or die "setsid: $!"; exec @ARGV' \
    "$ZSH_BIN" -ic "$probe" 2>"$SANDBOX/stderr" </dev/null)"
  assert_empty "$(sandbox_errors)"
  assert_contains "$output" "RESULT 0 "

  output="$(sandbox_terminal_zsh -ic "$probe")"
  assert_empty "$(sandbox_errors)" "on a terminal"
  assert_contains "$output" "RESULT 1 on"

  # A line editor that was turned off stays off.
  output="$(sandbox_terminal_zsh -i +Z -c "$probe")"
  assert_contains "$output" "RESULT 0 off"
}

test_fzf_lists_files_with_find_when_fd_is_blocked() {
  new_sandbox fzf_find
  make_stub "$STUBS/fd" 'exit 1'
  make_stub "$STUBS/fzf" 'print ":"'
  local output
  output="$(sandbox_zsh -ic "$FZF_PROBE")"
  assert_contains "$output" "RESULT default find . -type f"
  assert_contains "$output" "RESULT files find . -type f"
  assert_not_contains "$output" "RESULT dirs fd"
  assert_contains "$output" "RESULT alias find . -type f"
}

test_local_and_work_files_can_replace_the_fzf_commands() {
  new_sandbox fzf_overrides
  make_stub "$STUBS/fd" ''
  make_stub "$STUBS/fzf" 'print ":"'
  local work="$SANDBOX/.dotfiles/.dotfiles.private/lib/shell"
  mkdir -p "$work"
  print 'export FZF_CTRL_T_COMMAND=work-files' >"$work/work-aliases.zsh"
  print 'export FZF_ALT_C_COMMAND=local-dirs' >"$SANDBOX/.zshrc.local"
  local output
  output="$(sandbox_zsh -ic "$FZF_PROBE
    print -r -- \"RESULT leftover \${(k)parameters[(I)*work_config]}.\"")"
  assert_contains "$output" "RESULT files work-files"
  assert_contains "$output" "RESULT dirs local-dirs"
  assert_contains "$output" "RESULT leftover ." "zshrc left a variable in the shell"
}

test_theme_switch_updates_fzf_and_returns_the_status() {
  new_sandbox theme
  mkdir -p "$SANDBOX/.config/theme"
  print 'export FZF_COLOR=dark' >"$SANDBOX/.config/theme/current-theme.sh"
  print 'FZF_DEFAULT_OPTS+=" --cycle"' >"$SANDBOX/.zshrc.local"
  make_stub "$STUBS/theme" '
    [[ "$1" == day ]] || exit 3
    print "export FZF_COLOR=light" >"$HOME/.config/theme/current-theme.sh"'
  local output
  output="$(sandbox_zsh -ic 'print -r -- "RESULT start $FZF_DEFAULT_OPTS"
    theme bogus; print -r -- "RESULT bogus $?"
    theme day; print -r -- "RESULT day $?"
    zsh -fc "print -r -- \"RESULT child \$FZF_DEFAULT_OPTS\""')"
  assert_match "$output" 'RESULT start [^
]*--color=dark --cycle'
  assert_contains "$output" "RESULT bogus 3"
  assert_contains "$output" "RESULT day 0"
  assert_match "$output" 'RESULT child [^
]*--color=light --cycle'
}

# Replace the file of the current theme, as switch-theme.sh does.
# Usage: write_theme <fzf color> <bat theme>
write_theme() {
  local file="$SANDBOX/.config/theme/current-theme.sh"
  mkdir -p "${file:h}"
  print -rl -- "export FZF_COLOR=$1" "export BAT_THEME=$2" >"$file.new"
  mv -f "$file.new" "$file"
}

# Run an interactive shell that reads its commands from stdin, one per prompt.
# "switch <arguments>" stands for write_theme in another shell.
zsh_at_the_prompt() {
  local SANDBOX_ENV=("${SANDBOX_ENV[@]}" SANDBOX="$SANDBOX")
  {
    print -r -- "switch() { ( $functions[write_theme] ) }"
    cat
  } | sandbox_env "$ZSH_BIN" -is 2>"$SANDBOX/stderr"
}

test_theme_is_read_from_the_directory_that_the_switcher_writes_to() {
  new_sandbox theme_xdg
  write_theme light New
  mv "$SANDBOX/.config" "$SANDBOX/xdg"
  # A leftover from the time before XDG_CONFIG_HOME was set.
  write_theme dark Old

  local probe='print -r -- "RESULT $BAT_THEME $FZF_COLOR"'
  local -a SANDBOX_ENV=(XDG_CONFIG_HOME="$SANDBOX/xdg")
  assert_contains "$(sandbox_zsh -ic "$probe")" "RESULT New light"
  SANDBOX_ENV=(XDG_CONFIG_HOME=)
  assert_contains "$(sandbox_zsh -ic "$probe")" "RESULT Old dark" "an empty value counts as unset"
}

test_open_shells_follow_a_theme_switch() {
  new_sandbox theme_follow
  write_theme dark Night
  local output
  output="$(zsh_at_the_prompt <<'COMMANDS'
print -r -- "RESULT start $BAT_THEME $FZF_DEFAULT_OPTS"
switch light Day
print -r -- "RESULT switched $BAT_THEME $FZF_DEFAULT_OPTS"
BAT_THEME=mine
print -r -- "RESULT unchanged $BAT_THEME"
rm -r ~/.config/theme
print -r -- "RESULT removed $BAT_THEME"
COMMANDS
)"
  assert_match "$output" 'RESULT start Night [^
]*--color=dark'
  assert_match "$output" 'RESULT switched Day [^
]*--color=light'
  assert_contains "$output" "RESULT unchanged mine" "the file was loaded again"
  assert_contains "$output" "RESULT removed mine"
  assert_not_contains "$(<"$SANDBOX/stderr")" "current-theme.sh"
}

test_shell_with_a_local_theme_keeps_it() {
  new_sandbox theme_keep_local
  write_theme dark Night
  make_stub "$SANDBOX/.dotfiles/src/theme/switch-theme.sh" '
    [[ "$2" == storm ]] || exit 1
    print "export FZF_COLOR=light BAT_THEME=Local"'
  make_stub "$STUBS/theme" ''
  local output
  output="$(zsh_at_the_prompt <<'COMMANDS'
theme-local bogus; print -r -- "RESULT bogus $?"
switch light Day
print -r -- "RESULT follows $BAT_THEME"
theme-local storm; print -r -- "RESULT storm $?"
switch dark Night
print -r -- "RESULT keeps $BAT_THEME"
theme night
print -r -- "RESULT global $BAT_THEME"
switch light Day
print -r -- "RESULT follows again $BAT_THEME"
COMMANDS
)"
  assert_contains "$output" "RESULT bogus 1"
  assert_contains "$output" "RESULT follows Day" "a failed theme-local detached the shell"
  assert_contains "$output" "RESULT storm 0"
  assert_contains "$output" "RESULT keeps Local"
  assert_contains "$output" "RESULT global Night"
  assert_contains "$output" "RESULT follows again Day"
}

test_theme_local_updates_fzf() {
  new_sandbox theme_local
  make_stub "$SANDBOX/.dotfiles/src/theme/switch-theme.sh" 'print "export FZF_COLOR=light"'
  local output
  output="$(sandbox_zsh -ic 'print -r -- "RESULT start $FZF_DEFAULT_OPTS"
    theme-local day; print -r -- "RESULT day $? $FZF_DEFAULT_OPTS"')"
  assert_match "$output" 'RESULT start [^
]*--color=dark'
  assert_match "$output" 'RESULT day 0 [^
]*--color=light'
}

# --- Web server -------------------------------------------------------------

test_serve_is_reachable_from_this_computer_only() {
  local python
  python="$(python3 -c 'import sys; print(sys.executable)' 2>/dev/null)" ||
    { skip "python3 is not installed"; return; }
  new_sandbox serve
  print -r -- marker >"$SANDBOX/page"
  # exec: the process in the file is the server, which this test has to stop.
  make_stub "$STUBS/python3" "print \$\$ >\"\$HOME/pid\"; exec ${(q)python} \"\$@\""
  local -a SANDBOX_ENV=(PYTHONUNBUFFERED=1)
  local -F deadline=$((SECONDS + 30))
  zmodload zsh/zselect
  # Port 0 is any free port. The server prints the address that it listens on.
  sandbox_zsh -ic 'cd ~ && serve 0' >"$SANDBOX/output" &
  {
    while (( SECONDS < deadline )) && ! grep -q "^Serving" "$SANDBOX/output"; do
      zselect -t 5
    done
    local output="$(<"$SANDBOX/output")"
    assert_contains "$output" "Serving HTTP on 127.0.0.1 port " "$(sandbox_errors)" || return
    local url="${${output#*\(}%%\)*}"
    assert_equals "$(sandbox_env curl -fsS "${url}page")" marker
  } always {
    [[ -s "$SANDBOX/pid" ]] && kill "$(<"$SANDBOX/pid")"
    wait
  }
}

run_test_functions
run_tests
