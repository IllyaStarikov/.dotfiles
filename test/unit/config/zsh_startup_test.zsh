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

# A program that listens on a socket as ssh-agent does. Usage: zsh -fc <this> agent <kind> <socket>
#   keys     answers that it has one key
#   many     answers that it has 256 keys
#   empty    answers that it has none, as the agent of macOS does before its first use
#   refuses  answers with a refusal
#   drip     sends the answer of "keys" one byte every 0.3 s
#   partial  sends four bytes of an answer and keeps the connection open. The last one
#            starts a character of two bytes in UTF-8
#   short    sends one byte and closes the connection
#   stutter  sends two bytes and closes the first connection. It answers the rest like "keys"
#   silent   accepts a connection and never answers, as sshd does for a forwarded agent
#            whose machine went away, and as ssh-agent does while it asks its user
#   late     closes the first connection after half a second, and is "silent" after that
#   hangup   closes every connection without an answer
#   busy     closes the first connection without an answer, and every one that comes
#            within 20 ms of the one before, as some forwarded agents do. It answers the
#            rest like "keys"
# Like ssh-agent, it gives its answer only to the question for the keys, which is message
# 11, refuses every other question, and keeps the connection open after its answer. Unlike
# ssh-agent, it takes one connection at a time: no test starts two shells at once on one
# agent. <socket>.log gets a line "connection" for every connection, and a line "question"
# for every question that the program reads, which it does not do on a connection that it
# closes at once. "silent" adds a line "held <n> ms" with the time that the shell stayed,
# when the shell has hung up or after three seconds. The program ends after a minute
# without a connection, so that a test run that was stopped leaves no process behind.
readonly AGENT_PROGRAM='
  zmodload zsh/net/socket zsh/zselect zsh/datetime
  LC_ALL=C
  trap "" PIPE
  kind=$1 socket=$2
  integer count=0 ms
  float last=0 since
  printf -v for_the_keys "\x00\x00\x00\x01\x0b"
  zsocket -l $socket || exit
  listener=$REPLY
  while zselect -t 6000 -r $listener && zsocket -a $listener; do
    client=$REPLY
    since=$EPOCHREALTIME
    print connection >>$socket.log
    (( count++ ))
    reaction=$kind
    [[ $kind == busy ]] && (( count == 1 || since - last < 0.02 )) && reaction=hangup
    [[ $kind == stutter ]] && (( count == 1 )) && reaction=two-bytes
    [[ $kind == late ]] && { (( count == 1 )) && reaction=wait || reaction=silent }
    # Not "last=$since": the text of a float has ten digits, which is whole seconds here.
    (( last = since ))
    request=
    # A shell that only looks whether an agent listens sends nothing and hangs up.
    if [[ $reaction != hangup ]] && zselect -t 300 -r $client; then
      read -r -k 5 -u $client request && print question >>$socket.log
    fi
    case $reaction in
      (silent)
        # Wait for the shell to hang up, for three seconds at most.
        if [[ -n $request ]]; then
          zselect -t 300 -r $client
          ms=$(( (EPOCHREALTIME - since) * 1000 ))
          print "held $ms ms" >>$socket.log
        fi
        continue
        ;;
      (partial)
        print -n -u $client "\x00\x00\x01\xc3" 2>/dev/null
        continue
        ;;
      (wait) zselect -t 50 ;;
      (short) print -n -u $client "\x00" 2>/dev/null ;;
      (two-bytes) print -n -u $client "\x00\x00" 2>/dev/null ;;
      (drip)
        # No key follows the number of keys: zshenv reads no further.
        for byte in 00 00 00 05 0c 00 00 00 01; do
          print -n -u $client "\x$byte" 2>/dev/null || break
          zselect -t 30
        done
        ;;
      (keys|many|empty|refuses|busy|stutter)
        if [[ -n $request ]]; then
          answer="\x00\x00\x00\x01\x05"
          if [[ $request == $for_the_keys ]]; then
            case $kind in
              (keys|busy|stutter) answer="\x00\x00\x00\x05\x0c\x00\x00\x00\x01" ;;
              (many) answer="\x00\x00\x00\x05\x0c\x00\x00\x01\x00" ;;
              (empty) answer="\x00\x00\x00\x05\x0c\x00\x00\x00\x00" ;;
            esac
          fi
          print -n -u $client "$answer" 2>/dev/null
          continue
        fi
        ;;
    esac
    exec {client}>&-
  done'

typeset -a AGENT_PIDS=()

# What sshd sets for a login from another machine.
readonly SSH_LOGIN='SSH_CONNECTION=192.0.2.7 50000 192.0.2.1 22'

# new_sandbox for a test with agents. Sets SOCKETS, a directory for their sockets. The path
# of a socket has a limit of about 100 characters, and a shell connects through the link in
# its home. The directory that the runner gives is short enough. A test file that was
# started by hand has a longer one, and gets a home in /tmp/zsh-agent.*, which stays there
# when the test is stopped from outside.
new_agent_home() {
  AGENT_TMP=
  if (( ${#TEST_TMP_DIR} > 50 )); then
    AGENT_TMP="$(mktemp -d /tmp/zsh-agent.XXXXXX)" || return
    TEST_TMP_DIR="$AGENT_TMP" new_sandbox "$1"
  else
    new_sandbox "$1"
  fi
  SOCKETS="$SANDBOX/a"
  mkdir "$SOCKETS"
  macos_agent
}

# Start agents in SOCKETS, each at the socket of its name. The kind "gone" is a socket that
# nobody listens on, which is what an agent that was stopped leaves behind.
# Usage: start_agents <kind>|<name>=<kind>...
start_agents() {
  zmodload zsh/net/socket zsh/zselect
  AGENT_PIDS=()
  local agent name kind REPLY
  local -F deadline=$((SECONDS + 20))
  for agent; do
    name="${agent%%=*}" kind="${agent#*=}"
    if [[ "$kind" == gone ]]; then
      zsocket -l "$SOCKETS/$name" && exec {REPLY}>&-
    else
      "$ZSH_BIN" -fc "$AGENT_PROGRAM" agent "$kind" "$SOCKETS/$name" &
      AGENT_PIDS+=($!)
    fi
  done
  for agent; do
    until [[ -S "$SOCKETS/${agent%%=*}" ]]; do
      if (( SECONDS > deadline )); then
        fail "the agent ${agent%%=*} did not start"
        stop_agents
        return 1
      fi
      zselect -t 2
    done
  done
  return 0
}

stop_agents() {
  if (( ${#AGENT_PIDS} )); then
    kill "${AGENT_PIDS[@]}" 2>/dev/null
    wait "${AGENT_PIDS[@]}" 2>/dev/null
  fi
  AGENT_PIDS=()
  rm -rf "$SOCKETS" ${AGENT_TMP:+"$AGENT_TMP"}
}

# How many lines with a word the log of an agent has. Usage: agent_log <name> <word>
agent_log() {
  if [[ -f "$SOCKETS/$1.log" ]]; then
    grep -c "$2" "$SOCKETS/$1.log"
  else
    print 0
  fi
  return 0
}

# How many connections an agent has had.
connections() {
  agent_log "$1" connection
}

# How many of them brought a question. A shell that only looks whether the agent listens
# asks none.
questions() {
  agent_log "$1" question
}

# For how many milliseconds the last shell stayed with a silent agent. The agent writes that
# when the shell has hung up, which this waits for. Prints "nothing" when no line comes,
# which no check takes for a number.
held() {
  local -F deadline=$((SECONDS + 10))
  local line=
  until [[ -n "$line" ]] || (( SECONDS > deadline )); do
    line="$(grep held "$SOCKETS/$1.log" 2>/dev/null | tail -1)"
    [[ -n "$line" ]] || zselect -t 5
  done
  print -r -- "${${=line}[2]:-nothing}"
}

# Stand in for launchctl, which shows the agent that macOS starts for a user. Without a
# socket it shows none, as for a user who is not logged in at the screen. No test may reach
# the real launchctl, which shows the real agent: new_agent_home calls this. It makes a
# stand-in and not a program, since macOS checks every new program at its first start, and
# the tests call this about fifty times. make_stub would write through the link of a
# stand-in: a test that wants another launchctl removes this one first.
# Usage: macos_agent [socket]
macos_agent() {
  local -a shown=('gui/501 = {' $'\ttype = login' '')
  [[ -n "${1:-}" ]] && shown+=($'\tenvironment = {' $'\t\tSSH_AUTH_SOCK => '"$1" $'\t}' '')
  shown+=($'\tservices = {' $'\t}' '}')
  mkdir -p "$STUBS"
  stand_in "$STUBS/launchctl" <<EOF
printf '%s\n' "launchctl \$*" >>"\$STUB_LOG"
/bin/cat <<'SHOWN'
${(F)shown}
SHOWN
EOF
}

# Start an agent whose socket is where the link belongs, as "ssh-agent -a" does.
# Usage: agent_in_place_of_the_link <kind>
agent_in_place_of_the_link() {
  local socket="$SANDBOX/.ssh/ssh_auth_sock"
  local -F deadline=$((SECONDS + 20))
  "$ZSH_BIN" -fc "$AGENT_PROGRAM" agent "$1" "$socket" &
  AGENT_PIDS+=($!)
  until [[ -S "$socket" ]] || (( SECONDS > deadline )); do
    zselect -t 2
  done
}

# Start a terminal, which is an interactive shell, and print the SSH_AUTH_SOCK that its
# commands get: "unset" where the variable is not in their environment.
terminal_agent() {
  local probe='print -r -- "RESULT $(/usr/bin/printenv SSH_AUTH_SOCK || print unset)"'
  local output="$(sandbox_zsh -ic "$probe")"
  print -r -- "${${(M)${(@f)output}:#RESULT *}#RESULT }"
}

# The same for a script.
script_agent() {
  sandbox_zsh -c '/usr/bin/printenv SSH_AUTH_SOCK || print unset'
}

test_agent_variable_stays_unset_without_an_agent() {
  new_sandbox agent_none
  macos_agent
  assert_equals "$(script_agent)" unset
  assert_equals "$(terminal_agent)" unset
  # Also in tmux, where the variable may be missing in a session that had an agent before.
  local -a SANDBOX_ENV=(TMUX="$SANDBOX/tmux,1,0")
  assert_equals "$(terminal_agent)" unset
  # A variable that names no socket is no agent either.
  SANDBOX_ENV=(SSH_AUTH_SOCK="$SANDBOX/none")
  assert_equals "$(script_agent)" "$SANDBOX/none"
  assert_equals "$(terminal_agent)" "$SANDBOX/none"
  assert_empty "$(print -r -- "$SANDBOX"/.ssh/ssh_auth_sock(N@))" "a link to no agent"
  # Nor is a plain file where the link belongs, and it stays.
  SANDBOX_ENV=()
  mkdir -p "$SANDBOX/.ssh"
  : >"$SANDBOX/.ssh/ssh_auth_sock"
  assert_equals "$(script_agent)" unset "a plain file"
  assert_equals "$(terminal_agent)" unset "a plain file"
  SANDBOX_ENV=(TMUX="$SANDBOX/tmux,1,0")
  assert_equals "$(terminal_agent)" unset "a plain file, in tmux"
  assert_equals "$(print -r -- "$SANDBOX"/.ssh/ssh_auth_sock(N.:t))" ssh_auth_sock "a plain file"
  assert_equals "$(logged '^launchctl')" 0 "a shell without a link looked for the agent of macOS"
}

test_agent_link_is_created_in_a_new_home() {
  new_agent_home agent_new_home || return
  start_agents empty || return
  {
    rmdir "$SANDBOX/.ssh"
    local link="$SANDBOX/.ssh/ssh_auth_sock"
    local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/empty")
    assert_equals "$(script_agent)" "$link"
    assert_empty "$(<"$SANDBOX/stderr")"
    assert_equals "$(readlink "$link")" "$SOCKETS/empty"
    assert_equals "$(printf '%o' $(( $(zstat +mode "$SANDBOX/.ssh") & 8#777 )))" 700
    # A link that is right stays, because ssh may be reading it at this moment.
    local inode="$(zstat -L +inode "$link")"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(zstat -L +inode "$link")" "$inode" "the next shell made a new link"
  } always {
    stop_agents
  }
}

# A shell that was given no agent uses the linked one. The commands that it starts need the
# variable in their environment.
test_shell_without_an_agent_gets_the_linked_one() {
  new_agent_home agent_given_none || return
  start_agents keys || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock"
    ln -s "$SOCKETS/keys" "$link"
    assert_equals "$(script_agent)" "$link"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys"
    assert_equals "$(logged '^launchctl')" 0
  } always {
    stop_agents
  }
}

test_script_with_its_own_agent_leaves_the_link_alone() {
  new_agent_home agent_script || return
  start_agents empty keys silent || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock"
    ln -s "$SOCKETS/empty" "$link"
    local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/keys")
    assert_equals "$(script_agent)" "$SOCKETS/keys"
    assert_equals "$(readlink "$link")" "$SOCKETS/empty"

    # A script connects to no agent, because that costs time in every script. So it cannot
    # tell that the linked agent is silent.
    ln -sfn "$SOCKETS/silent" "$link"
    SANDBOX_ENV=(SSH_AUTH_SOCK="$link")
    assert_equals "$(script_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/silent"
    assert_equals "$(connections empty) $(connections keys) $(connections silent)" "0 0 0"
  } always {
    stop_agents
  }
}

# A terminal window on this machine has the agent of macOS, which starts out without keys.
test_new_window_takes_the_link_for_its_agent() {
  new_agent_home agent_window || return
  start_agents empty keys || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock"
    # The first one in a new home.
    local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/empty")
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/empty"
    # Also from an agent with keys, which a login from another machine has left: that one
    # is silent as soon as its machine sleeps.
    ln -sfn "$SOCKETS/keys" "$link"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/empty"
    # A shell that "ssh-agent zsh" started keeps the agent that was made for it.
    ln -sfn "$SOCKETS/keys" "$link"
    SANDBOX_ENV+=("$SSH_LOGIN" SSH_AGENT_PID=1)
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/empty"
    assert_equals "$(logged '^launchctl')" 0
    assert_empty "$(sandbox_errors)"
  } always {
    stop_agents
  }
}

test_login_with_keys_takes_the_link() {
  new_agent_home agent_keys || return
  start_agents empty keys many older=keys || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock"
    ln -s "$SOCKETS/empty" "$link"
    local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/keys" "$SSH_LOGIN")
    # So that older tmux panes find the keys of the new login.
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys"
    assert_empty "$(sandbox_errors)"
    # Also when the linked agent has keys: the newest login is the one in use.
    ln -sfn "$SOCKETS/older" "$link"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys"
    # The number of keys has four bytes. With 256 keys the last one is zero.
    SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/many" "$SSH_LOGIN")
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/many" "256 keys"
  } always {
    stop_agents
  }
}

# A login from a machine whose agent has no keys. Its forwarded agent is of no use to the
# other shells, and it stops answering when that machine goes to sleep.
test_login_without_keys_leaves_a_link_that_works() {
  new_agent_home agent_no_keys || return
  start_agents empty keys refuses hangup forwarded=empty || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock" kind
    local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/forwarded" "$SSH_LOGIN")
    # One that hangs up is not silent: ssh does not wait for it.
    for kind in empty keys refuses hangup; do
      ln -sfn "$SOCKETS/$kind" "$link"
      # The login uses the link as well: tmux copies its variable into new panes.
      assert_equals "$(terminal_agent)" "$link" "$kind"
      assert_equals "$(readlink "$link")" "$SOCKETS/$kind" "$kind"
    done
    # A forwarded agent that refuses to list its keys counts as one without keys.
    ln -sfn "$SOCKETS/empty" "$link"
    SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/refuses" "$SSH_LOGIN")
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/empty" "own agent refuses"
    assert_equals "$(logged '^launchctl')" 0
  } always {
    stop_agents
  }
}

# What made "git commit" wait for hours in every tmux pane: the link led to a forwarded
# agent, and its machine went away without closing the connection.
test_login_without_keys_replaces_a_link_that_does_not_answer() {
  new_agent_home agent_replaced || return
  start_agents empty silent gone refuses forwarded=empty || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock" kind
    local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/forwarded" "$SSH_LOGIN")
    # The agent of macOS comes first, because it does not go away.
    macos_agent "$SOCKETS/empty"
    for kind in silent gone none; do
      ln -sfn "$SOCKETS/$kind" "$link"
      assert_equals "$(terminal_agent)" "$link" "$kind"
      assert_equals "$(readlink "$link")" "$SOCKETS/empty" "$kind"
      assert_empty "$(sandbox_errors)" "$kind"
    done
    rm "$link"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/empty" "without a link"
    # In tmux as well: a shell that brings an agent is no pane that only looks.
    SANDBOX_ENV+=(TMUX="$SANDBOX/tmux,1,0")
    ln -sfn "$SOCKETS/silent" "$link"
    assert_equals "$(terminal_agent)" "$link" "in tmux"
    assert_equals "$(readlink "$link")" "$SOCKETS/empty" "in tmux"
    SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/forwarded" "$SSH_LOGIN")
    assert_equals "$(logged "^launchctl print gui/$UID\$")" 5

    # Linux has no such agent, and macOS shows none to a user who is not logged in at the
    # screen. An agent without keys is better than one that makes ssh wait.
    macos_agent
    for kind in silent gone; do
      ln -sfn "$SOCKETS/$kind" "$link"
      assert_equals "$(terminal_agent)" "$link" "$kind, no agent of macOS"
      assert_equals "$(readlink "$link")" "$SOCKETS/forwarded" "$kind, no agent of macOS"
    done
    # So is one that refuses to list its keys.
    SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/refuses" "$SSH_LOGIN")
    ln -sfn "$SOCKETS/silent" "$link"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/refuses"
    SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/forwarded" "$SSH_LOGIN")

    # The agent of macOS is the linked one that is silent: it is not asked a second time.
    macos_agent "$SOCKETS/silent"
    ln -sfn "$SOCKETS/silent" "$link"
    local -i asked=$(connections silent)
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/forwarded"
    assert_equals "$(( $(connections silent) - asked ))" 1
  } always {
    stop_agents
  }
}

test_agent_that_does_not_answer_never_takes_the_link() {
  new_agent_home agent_refused || return
  start_agents empty silent hangup drip partial short gone || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock" kind
    local -a SANDBOX_ENV
    ln -s "$SOCKETS/empty" "$link"
    zmodload zsh/datetime
    local -F start=$EPOCHREALTIME
    # "drip" needs 2.4 s for its answer: the second is for the whole answer. A shell that
    # read the answer in one piece would wait for the rest of "partial" without end, and so
    # would one that read characters in the locale of a terminal, and not bytes. "short"
    # hangs up after one byte, which is no answer.
    for kind in silent hangup drip partial short gone; do
      SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/$kind" LANG=en_US.UTF-8)
      assert_equals "$(terminal_agent)" "$link" "$kind"
      assert_equals "$(readlink "$link")" "$SOCKETS/empty" "$kind"
      assert_empty "$(sandbox_errors)" "$kind"
    done
    # A shell that waits without end goes on when the agent of this test ends, after a
    # minute. The six terminals take about five seconds.
    local -i ms=$(( (EPOCHREALTIME - start) * 1000 ))
    assert_less_than "$ms" 40000 "a terminal waited for more than its second"
    # One that hangs up is asked once more, and no more than that.
    assert_equals "$(connections hangup) $(connections short)" "2 2"
    assert_equals "$(connections silent)" 1
  } always {
    stop_agents
  }
}

# zsh ends when it writes to a connection that the other side has closed, unless the
# signal for that is ignored. The question to the agent is held back here for 0.2 s, so
# that the agent has hung up by then.
test_terminal_survives_an_agent_that_has_hung_up() {
  new_agent_home agent_pipe || return
  start_agents empty hangup || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock"
    ln -s "$SOCKETS/empty" "$link"
    print -r -- 'zmodload zsh/zselect
      print() {
        [[ "$*" == *"\\x0b" ]] && zselect -t 20
        builtin print "$@"
      }' >"$SANDBOX/.env.zsh"
    local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/hangup")
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(connections hangup)" 2
    assert_empty "$(sandbox_errors)"
  } always {
    stop_agents
  }
}

# The question leaves nothing in the shell: no function, no ignored signal, no connection.
test_terminal_keeps_nothing_of_the_question() {
  new_agent_home agent_leftovers || return
  start_agents keys silent || return
  {
    # "trap" in a command substitution shows nothing: a subshell forgets the list.
    local kind probe='trap >$HOME/traps
      print -r -- "RESULT [$(<$HOME/traps)] [${(ok)functions[(I)*agent*|point_link]}]" \
        "[${+reply} ${+REPLY}]" /dev/fd/<3-9>(N)'
    local -a SANDBOX_ENV
    # What a shell without an agent has.
    local terminal="$(sandbox_zsh -ic "$probe" | grep RESULT)" script="$(sandbox_zsh -c "$probe")"
    assert_contains "$terminal" "RESULT [] []" || return
    assert_contains "$script" "RESULT [] [] [0 0]"
    for kind in keys silent; do
      SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/$kind")
      assert_equals "$(sandbox_zsh -ic "$probe" | grep RESULT)" "$terminal" "$kind"
      assert_equals "$(sandbox_zsh -c "$probe")" "$script" "$kind, in a script"
    done
    # A tmux pane, which only looks whether the linked agent listens.
    SANDBOX_ENV=(SSH_AUTH_SOCK="$SANDBOX/.ssh/ssh_auth_sock")
    assert_equals "$(sandbox_zsh -ic "$probe" | grep RESULT)" "$terminal" "a pane"
  } always {
    stop_agents
  }
}

# Ctrl-C while the shell waits for an agent would skip the rest of the startup files. That
# leaves a shell without its configuration, which still has the silent agent.
test_ctrl_c_during_the_wait_does_not_skip_the_startup() {
  new_agent_home agent_int || return
  start_agents silent || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock" output="$SANDBOX/output"
    local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/silent")
    # The helper runs in a subshell, so the terminal says which process it is.
    print -r -- 'print -r -- $$ >$HOME/pid' >"$SANDBOX/.env.zsh"
    zmodload zsh/datetime
    local -F start=$EPOCHREALTIME
    sandbox_env "$ZSH_BIN" -ic 'print -r -- "RESULT $SSH_AUTH_SOCK"' \
      >"$output" 2>/dev/null </dev/null &
    local job=$!
    until (( $(connections silent) || EPOCHREALTIME - start > 20 )); do
      zselect -t 2
    done
    assert_file_exists "$SANDBOX/pid" || return
    kill -INT "$(<"$SANDBOX/pid")"
    local -F sent=$(( EPOCHREALTIME - start ))
    wait $job
    local -i shell_status=$?
    # The shell waits for a second from its question on, which came after the start.
    if (( sent >= 1 )); then
      skip "the signal came too late, after ${sent} s: the machine is too busy"
      return
    fi
    assert_equals "$shell_status" 0
    assert_contains "$(<"$output")" "RESULT $link"
  } always {
    stop_agents
  }
}

test_agent_that_hangs_up_once_is_asked_again() {
  new_agent_home agent_busy || return
  start_agents empty busy stutter || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock"
    ln -s "$SOCKETS/empty" "$link"
    local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/busy" "$SSH_LOGIN")
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/busy"
    # One that sent a part of an answer before it hung up: the next answer starts anew.
    SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/stutter" "$SSH_LOGIN")
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/stutter" "a part of an answer"
    assert_equals "$(connections busy) $(connections stutter)" "2 2"
  } always {
    stop_agents
  }
}

# A shell in tmux has the link itself as its agent, so it has none to replace a dead one.
test_tmux_pane_replaces_a_dead_link_by_the_agent_of_macos() {
  new_agent_home agent_pane || return
  start_agents empty keys gone hangup || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock" kind
    local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$link")
    macos_agent "$SOCKETS/empty"
    for kind in gone none; do
      ln -sfn "$SOCKETS/$kind" "$link"
      assert_equals "$(terminal_agent)" "$link" "$kind"
      assert_equals "$(readlink "$link")" "$SOCKETS/empty" "$kind"
      assert_empty "$(sandbox_errors)" "$kind"
    done
    rm "$link"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/empty" "without a link"
    assert_equals "$(logged "^launchctl print gui/$UID\$")" 3
    # One that listens is not replaced, and nothing looks for another one.
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(logged '^launchctl')" 3

    # An agent of macOS that has keys is as good.
    macos_agent "$SOCKETS/keys"
    ln -sfn "$SOCKETS/gone" "$link"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys" "an agent of macOS with keys"

    # launchctl fails for a user without a session at the screen, and says so.
    rm "$STUBS/launchctl"
    make_stub "$STUBS/launchctl" 'print -u2 "Could not find domain for user gui: 501"
      exit 113'
    ln -sfn "$SOCKETS/gone" "$link"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/gone" "launchctl fails"
    assert_empty "$(sandbox_errors)" "launchctl fails"

    # Without an agent of macOS the link stays, so that a later shell can still repair it.
    macos_agent
    ln -sfn "$SOCKETS/gone" "$link"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/gone"
    macos_agent "$SOCKETS/gone"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/gone" "an agent of macOS that is gone too"
    macos_agent "$SOCKETS/hangup"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/gone" "an agent of macOS that hangs up"
  } always {
    stop_agents
  }
}

# An agent that waits for its user to confirm a key is silent for that time. A tmux pane
# that opens then must not take the link away from it. Neither may one whose connection
# the agent closes, as some forwarded agents do when several panes open together.
test_tmux_pane_leaves_an_agent_that_listens_alone() {
  new_agent_home agent_listens || return
  start_agents empty keys silent hangup || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock" kind inode
    local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$link")
    macos_agent "$SOCKETS/empty"
    for kind in keys silent hangup; do
      ln -sfn "$SOCKETS/$kind" "$link"
      inode="$(zstat -L +inode "$link")"
      assert_equals "$(terminal_agent)" "$link" "$kind"
      assert_equals "$(readlink "$link")" "$SOCKETS/$kind" "$kind"
      assert_equals "$(zstat -L +inode "$link")" "$inode" "$kind: the pane made a new link"
    done
    # tmux takes the variable out of a session when a client without one attaches. A pane
    # of that session is still a pane.
    SANDBOX_ENV=(TMUX="$SANDBOX/tmux,1,0")
    ln -sfn "$SOCKETS/silent" "$link"
    assert_equals "$(terminal_agent)" "$link" "a pane without the variable"
    assert_equals "$(readlink "$link")" "$SOCKETS/silent" "a pane without the variable"
    assert_equals "$(logged '^launchctl')" 0
    # It asks nothing either: a silent agent would give no answer.
    assert_equals "$(connections keys) $(connections silent)" "1 2"
    assert_equals "$(questions keys) $(questions silent)" "0 0" "a pane asked the agent"
  } always {
    stop_agents
  }
}

# ssh fails at once for a path that leads nowhere, and reads the key files. The next login
# makes the link, and this shell then has an agent again.
test_shell_with_a_silent_agent_gets_the_path_of_the_link() {
  new_agent_home agent_own_silent || return
  start_agents silent gone hangup || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock"
    local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/silent" "$SSH_LOGIN")
    assert_equals "$(terminal_agent)" "$link"
    # A socket that nobody listens on fails at once too, but nothing would repair it.
    SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/gone")
    assert_equals "$(terminal_agent)" "$link" "gone"
    # An agent that hangs up may answer the next time, so the shell keeps it.
    SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/hangup")
    assert_equals "$(terminal_agent)" "$SOCKETS/hangup"
    assert_empty "$(print -r -- "$link"(N@))" "a link to an agent that does not answer"
    # Each of them looked for the agent of macOS first.
    assert_equals "$(logged "^launchctl print gui/$UID\$")" 3
  } always {
    stop_agents
  }
}

# Before terminals asked, every shell got the path of a link whose socket was there. A shell
# that finds the linked agent gone, and none to replace it, still gets that path: it fails
# at once, and it works again after the next login has made the link.
test_shell_gets_the_path_of_a_dead_link_that_nothing_replaces() {
  new_agent_home agent_dead_link || return
  start_agents gone || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock" target
    local -a SANDBOX_ENV
    # A socket that nobody listens on, and a link that leads nowhere.
    for target in gone none; do
      ln -sfn "$SOCKETS/$target" "$link"
      SANDBOX_ENV=()
      assert_equals "$(terminal_agent)" "$link" "no variable, $target"
      SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/missing")
      assert_equals "$(terminal_agent)" "$link" "a path that is missing, $target"
      SANDBOX_ENV=(TMUX="$SANDBOX/tmux,1,0")
      assert_equals "$(terminal_agent)" "$link" "a pane without the variable, $target"
      assert_equals "$(readlink "$link")" "$SOCKETS/$target"
    done
    # The linked agent under its own path.
    ln -sfn "$SOCKETS/gone" "$link"
    SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/gone")
    assert_equals "$(terminal_agent)" "$link" "the path of the agent itself"
    assert_empty "$(sandbox_errors)"
  } always {
    stop_agents
  }
}

# "ssh-agent -a ~/.ssh/ssh_auth_sock" puts the socket itself where the link belongs.
test_terminal_uses_an_agent_whose_socket_is_at_the_path_of_the_link() {
  new_agent_home agent_socket || return
  start_agents empty silent || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock"
    local -a SANDBOX_ENV
    agent_in_place_of_the_link keys
    assert_equals "$(script_agent)" "$link"
    assert_equals "$(terminal_agent)" "$link"
    SANDBOX_ENV=(TMUX="$SANDBOX/tmux,1,0")
    assert_equals "$(terminal_agent)" "$link" "a pane without the variable"
    SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/silent" "$SSH_LOGIN")
    assert_equals "$(terminal_agent)" "$link" "a login whose own agent is silent"
    assert_equals "$(print -r -- "$link"(N=))" "$link" "the socket is gone"
    assert_equals "$(logged '^launchctl')" 0

    # One that is silent there keeps its socket, which could not get that name back, and
    # the agent may only be waiting for its user. The shell does not use it.
    kill $AGENT_PIDS[-1]
    wait $AGENT_PIDS[-1] 2>/dev/null
    rm "$link"
    agent_in_place_of_the_link silent
    macos_agent "$SOCKETS/empty"
    SANDBOX_ENV=()
    assert_equals "$(terminal_agent)" unset "a silent agent"
    # A tmux pane only looks whether it listens, as it does with a link.
    SANDBOX_ENV=(TMUX="$SANDBOX/tmux,1,0")
    assert_equals "$(terminal_agent)" "$link" "a silent agent, pane without the variable"
    SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/empty" "$SSH_LOGIN")
    assert_equals "$(terminal_agent)" "$SOCKETS/empty" "a silent agent, login without keys"
    assert_equals "$(print -r -- "$link"(N=))" "$link" "the socket of the silent agent is gone"
    assert_equals "$(logged '^launchctl')" 0 "a silent agent"

    # A socket that nobody listens on is replaced.
    kill $AGENT_PIDS[-1]
    wait $AGENT_PIDS[-1] 2>/dev/null
    SANDBOX_ENV=()
    assert_equals "$(terminal_agent)" "$link" "nobody listens"
    assert_equals "$(readlink "$link")" "$SOCKETS/empty" "nobody listens"

    # A window brings an agent of its own. Its link takes the place of such a socket, as it
    # did before terminals asked.
    rm "$link"
    agent_in_place_of_the_link silent
    SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/empty")
    assert_equals "$(terminal_agent)" "$link" "a window with an agent of its own"
    assert_equals "$(readlink "$link")" "$SOCKETS/empty" "a window with an agent of its own"
  } always {
    stop_agents
  }
}

# A window or a login whose own agent is gone, hangs up or is silent, and a login that
# forwards none. Such a shell uses the linked agent, so it has to know that it answers.
test_shell_without_an_agent_of_use_does_not_use_a_silent_link() {
  new_agent_home agent_no_use || return
  start_agents empty silent gone hangup mute=silent || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock" own
    local -a SANDBOX_ENV
    # What the shell is left with where nothing can take the place of the silent agent: its
    # own agent, which fails at once, or none. ssh then reads the key files.
    # "silent" is the linked agent under its own path, which a second window has, and a
    # terminal of an editor that kept the forwarded path of a login. "missing" is a path
    # without a socket.
    local -A left=(gone "$SOCKETS/gone" hangup "$SOCKETS/hangup" mute unset none unset
      silent unset missing "$SOCKETS/missing")
    for own in gone hangup mute none silent missing; do
      SANDBOX_ENV=("$SSH_LOGIN")
      [[ $own == none ]] || SANDBOX_ENV+=(SSH_AUTH_SOCK="$SOCKETS/$own")
      ln -sfn "$SOCKETS/silent" "$link"
      assert_equals "$(terminal_agent)" "$left[$own]" "$own"
      assert_equals "$(readlink "$link")" "$SOCKETS/silent" "$own"
    done
    # The same where macOS shows that very agent.
    macos_agent "$SOCKETS/silent"
    SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/silent")
    assert_equals "$(terminal_agent)" unset "a window whose agent of macOS is silent"
    # The agent of macOS takes its place.
    macos_agent "$SOCKETS/empty"
    for own in gone none silent; do
      SANDBOX_ENV=("$SSH_LOGIN")
      [[ $own == none ]] || SANDBOX_ENV+=(SSH_AUTH_SOCK="$SOCKETS/$own")
      ln -sfn "$SOCKETS/silent" "$link"
      assert_equals "$(terminal_agent)" "$link" "$own, with the agent of macOS"
      assert_equals "$(readlink "$link")" "$SOCKETS/empty" "$own, with the agent of macOS"
    done
    assert_empty "$(sandbox_errors)"
  } always {
    stop_agents
  }
}

# A login that waits for a silent agent must not undo the link that another login makes in
# that second.
test_login_keeps_a_link_that_was_made_while_it_waited() {
  new_agent_home agent_race || return
  start_agents empty keys silent forwarded=empty || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock"
    local -F deadline=$((SECONDS + 20))
    macos_agent "$SOCKETS/empty"
    sandbox_zsh -ic : >/dev/null   # the first shell of a new home also writes its caches
    local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/forwarded" "$SSH_LOGIN")
    ln -s "$SOCKETS/silent" "$link"
    sandbox_env "$ZSH_BIN" -ic : >/dev/null 2>&1 </dev/null &
    local login=$!
    until (( $(connections silent) || SECONDS > deadline )); do
      zselect -t 2
    done
    ln -sfn "$SOCKETS/keys" "$link"
    wait $login
    assert_equals "$(connections silent)" 1 "the login did not ask the linked agent"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys"

    # A shell that has nothing to put in the place of the silent agent uses the new link
    # as well. Left to what it found, it would use no agent.
    macos_agent
    SANDBOX_ENV=("$SSH_LOGIN")
    ln -sfn "$SOCKETS/silent" "$link"
    local -i asked=$(connections silent)
    deadline=$((SECONDS + 20))
    sandbox_env "$ZSH_BIN" -ic 'print -r -- "RESULT $(/usr/bin/printenv SSH_AUTH_SOCK)"' \
      >"$SANDBOX/output" 2>/dev/null </dev/null &
    login=$!
    until (( $(connections silent) > asked || SECONDS > deadline )); do
      zselect -t 2
    done
    ln -sfn "$SOCKETS/keys" "$link"
    wait $login
    assert_contains "$(<"$SANDBOX/output")" "RESULT $link" "a shell without an agent"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys" "a shell without an agent"
    macos_agent "$SOCKETS/empty"
    SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/forwarded" "$SSH_LOGIN")

    # Nor the one that is made later, while the login looks for the agent of macOS.
    ln -sfn "$SOCKETS/silent" "$link"
    rm "$STUBS/launchctl"
    make_stub "$STUBS/launchctl" "ln -sfn ${(q)SOCKETS}/keys ${(q)link}
      print -r -- $'\t\tSSH_AUTH_SOCK => '${(q)SOCKETS}/empty"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys" "during launchctl"
    # Also in a zsh without the module for the move, where the program ln makes the link.
    print -r -- 'zmodload() {
        [[ "$*" == *zsh/files* ]] && return 1
        builtin zmodload "$@"
      }' >"$SANDBOX/.env.zsh"
    ln -sfn "$SOCKETS/silent" "$link"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys" "during launchctl, without the module"
    rm "$SANDBOX/.env.zsh"

    # The same for a tmux pane with a dead link.
    SANDBOX_ENV=(SSH_AUTH_SOCK="$link")
    rm "$link"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys" "a pane"

    # And the one that is made at the last moment, when the new link lies ready beside it.
    macos_agent "$SOCKETS/empty"
    SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/forwarded" "$SSH_LOGIN")
    ln -sfn "$SOCKETS/silent" "$link"
    print -r -- "zf_ln() {
        builtin zf_ln \"\$@\" && /bin/ln -sfn ${(q)SOCKETS}/keys ${(q)link}
      }" >"$SANDBOX/.env.zsh"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys" "at the last moment"
    assert_equals "$(print -r -- "$SANDBOX"/.ssh/*(ND:t))" ssh_auth_sock "something was left behind"

    # The same for a tmux pane, whose linked agent is gone.
    SANDBOX_ENV=(SSH_AUTH_SOCK="$link")
    ln -sfn "$SOCKETS/none" "$link"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys" "at the last moment, a pane"

    # A link that leads nowhere since that moment has changed as well, and so has one that
    # is gone.
    SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/forwarded" "$SSH_LOGIN")
    ln -sfn "$SOCKETS/silent" "$link"
    print -r -- "zf_ln() {
        builtin zf_ln \"\$@\" && /bin/ln -sfn ${(q)SOCKETS}/none ${(q)link}
      }" >"$SANDBOX/.env.zsh"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/none" "at the last moment, to nowhere"
    ln -sfn "$SOCKETS/silent" "$link"
    print -r -- "zf_ln() {
        builtin zf_ln \"\$@\" && builtin zf_rm ${(q)link}
      }" >"$SANDBOX/.env.zsh"
    assert_equals "$(terminal_agent)" "$link"
    assert_empty "$(print -r -- "$SANDBOX"/.ssh/*(ND:t))" "at the last moment, removed"

    # A zsh without the module for the move looks once more before it starts ln.
    SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/forwarded" "$SSH_LOGIN")
    ln -sfn "$SOCKETS/silent" "$link"
    print -r -- "zmodload() {
        [[ \"\$*\" == *zsh/files* ]] || { builtin zmodload \"\$@\"; return }
        unfunction zmodload
        /bin/ln -sfn ${(q)SOCKETS}/keys ${(q)link}
        return 1
      }" >"$SANDBOX/.env.zsh"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys" "at the last moment, without the module"

    # So does a shell whose link leads to a directory. It replaces that link in place,
    # because a move would follow it. Here another shell has linked another directory.
    mkdir "$SANDBOX/directory" "$SANDBOX/other"
    ln -sfn "$SANDBOX/directory" "$link"
    print -r -- "zmodload() {
        builtin zmodload \"\$@\" || return
        [[ \"\$*\" == *zsh/files* ]] || return 0
        unfunction zmodload
        /bin/ln -sfn ${(q)SANDBOX}/other ${(q)link}
      }" >"$SANDBOX/.env.zsh"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SANDBOX/other" "at the last moment, a link to a directory"

    # A login that brings keys looked at no linked agent, and takes the link all the same.
    SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/keys" "$SSH_LOGIN")
    ln -sfn "$SOCKETS/silent" "$link"
    print -r -- "zf_ln() {
        builtin zf_ln \"\$@\" && /bin/ln -sfn ${(q)SOCKETS}/empty ${(q)link}
      }" >"$SANDBOX/.env.zsh"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys" "a login with keys"
  } always {
    stop_agents
  }
}

# A zsh that was built without the modules cannot ask. It does what every shell did before
# terminals asked: an agent counts when its socket is there.
test_terminal_without_the_socket_module_takes_the_link_unasked() {
  new_agent_home agent_no_module || return
  start_agents empty forwarded=silent || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock"
    ln -s "$SOCKETS/empty" "$link"
    print -r -- 'zmodload() {
        [[ "$*" == *zsh/net/socket* ]] && return 1
        builtin zmodload "$@"
      }' >"$SANDBOX/.env.zsh"
    local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/forwarded" "$SSH_LOGIN")
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/forwarded"
    # A tmux pane cannot look whether the linked agent listens, and leaves it alone.
    macos_agent "$SOCKETS/empty"
    SANDBOX_ENV=(SSH_AUTH_SOCK="$link")
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/forwarded" "a pane"
    # A link that leads nowhere is no agent then either.
    SANDBOX_ENV=()
    ln -sfn "$SOCKETS/none" "$link"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/empty" "a link that leads nowhere"
    assert_equals "$(connections forwarded) $(connections empty)" "0 0"
    assert_empty "$(sandbox_errors)"
  } always {
    stop_agents
  }
}

test_terminal_keeps_its_agent_when_the_link_cannot_be_made() {
  (( EUID )) || { skip "root can write to every directory"; return; }
  new_agent_home agent_read_only || return
  start_agents keys empty || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock"
    ln -s "$SOCKETS/empty" "$link"
    chmod 500 "$SANDBOX/.ssh"
    local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/keys")
    assert_equals "$(terminal_agent)" "$SOCKETS/keys"
    assert_equals "$(readlink "$link")" "$SOCKETS/empty"
    assert_empty "$(sandbox_errors)"

    # A move that fails leaves nothing beside the link, and the shell prints nothing.
    chmod 700 "$SANDBOX/.ssh"
    print -r -- 'zf_mv() {
        print -u2 "zf_mv: the move failed"
        return 1
      }' >"$SANDBOX/.env.zsh"
    assert_equals "$(terminal_agent)" "$SOCKETS/keys" "a move that fails"
    assert_equals "$(readlink "$link")" "$SOCKETS/empty" "a move that fails"
    assert_equals "$(print -r -- "$SANDBOX"/.ssh/*(ND:t))" ssh_auth_sock "a move that fails"
    assert_empty "$(sandbox_errors)" "a move that fails"
    rm "$SANDBOX/.env.zsh"

    # A directory where the link belongs: nothing is put into it.
    rm "$link"
    mkdir "$link"
    assert_equals "$(terminal_agent)" "$SOCKETS/keys" "a directory"
    assert_empty "$(print -r -- "$link"/*(ND))" "a directory"
    assert_empty "$(sandbox_errors)" "a directory"

    # A link that leads to a directory is replaced, by a script as well.
    rmdir "$link"
    mkdir "$SANDBOX/directory"
    ln -s "$SANDBOX/directory" "$link"
    assert_equals "$(terminal_agent)" "$link" "a link to a directory"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys" "a link to a directory"
    ln -sfn "$SANDBOX/directory" "$link"
    assert_equals "$(script_agent)" "$link" "a link to a directory, script"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys" "a link to a directory, script"
    assert_empty "$(print -r -- "$SANDBOX"/directory/*(ND))" "a link to a directory"
  } always {
    chmod 700 "$SANDBOX/.ssh"
    stop_agents
  }
}

# "ln -sfn" removes the old link and then makes the new one. A shell that starts in between
# finds no link, and takes that for an agent that is gone. So the new link is made beside
# the old one and moved over it, which is one step.
test_link_is_replaced_in_one_step() {
  new_agent_home agent_one_step || return
  start_agents empty keys || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock"
    make_stub "$STUBS/ln" 'exec /bin/ln "$@"'
    ln -s "$SOCKETS/empty" "$link"
    # Writes down where the link led at the moment of the move, and the name of the link
    # that was moved over it, with "pid" for the process id of the shell. A stale file of
    # that name, from an earlier shell with the same process id, is in the way.
    print -r -- ': >$HOME/.ssh/ssh_auth_sock.$$
      zf_mv() {
        local from="$@[-2]" to="$@[-1]"
        print -r -- "${to:A} ${${from:t}/$$/pid}" >>$HOME/moves
        builtin zf_mv "$@"
      }' >"$SANDBOX/.env.zsh"
    local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/keys")
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys"
    assert_equals "$(<"$SANDBOX/moves")" "${SOCKETS:A}/empty ssh_auth_sock.pid" \
      "the old link was not there until the new one came"
    assert_equals "$(logged '^ln ')" 0 "the program ln replaced the link"
    assert_equals "$(print -r -- "$SANDBOX"/.ssh/*(ND:t))" ssh_auth_sock "something was left behind"

    # A link that leads nowhere is moved over in the same way. Such a link has no place
    # that it leads to, so the line names the link itself.
    ln -sfn "$SOCKETS/none" "$link"
    assert_equals "$(terminal_agent)" "$link" "a link that leads nowhere"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys" "a link that leads nowhere"
    assert_equals "$(tail -1 "$SANDBOX/moves")" "${link:h:A}/${link:t} ssh_auth_sock.pid" \
      "a link that leads nowhere was not moved over"

    # A file that nobody may write to is replaced as well, as "ln -sfn" did.
    rm "$link" "$SANDBOX/.env.zsh"
    : >"$link"
    chmod 400 "$link"
    assert_equals "$(terminal_agent)" "$link" "a read-only file"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys" "a read-only file"

    # A link that leads to a directory cannot be moved over, because the move would follow
    # it. The shell replaces that one in place, without the program ln, which takes
    # milliseconds to start.
    mkdir "$SANDBOX/directory"
    ln -sfn "$SANDBOX/directory" "$link"
    assert_equals "$(terminal_agent)" "$link" "a link to a directory"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys" "a link to a directory"
    assert_empty "$(print -r -- "$SANDBOX"/directory/*(ND))" "a link to a directory"
    assert_equals "$(logged '^ln ')" 0 "the program ln replaced a link"

    # A zsh without the module for it has only that program.
    print -r -- 'zmodload() {
        [[ "$*" == *zsh/files* ]] && return 1
        builtin zmodload "$@"
      }' >"$SANDBOX/.env.zsh"
    ln -sfn "$SOCKETS/empty" "$link"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys" "without the module"
    assert_equals "$(logged '^ln -sfn ')" 1 "without the module"
  } always {
    stop_agents
  }
}

test_dead_agent_is_replaced_by_a_live_one() {
  new_agent_home agent_dead || return
  start_agents empty keys || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock"
    # The shell inherited a dead agent, and the link leads to a live one.
    ln -s "$SOCKETS/empty" "$link"
    local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/none")
    assert_equals "$(script_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/empty"
    # The link leads to a dead agent, and the shell inherited a live one.
    ln -sfn "$SOCKETS/none" "$link"
    SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/keys")
    assert_equals "$(script_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/keys"
  } always {
    stop_agents
  }
}

# A login without keys asks the linked agent and the one of macOS, for a second each. Its
# own agent has answered before that. Each silent agent says how long the shell stayed: the
# time of the whole start would count the load of the machine as well.
test_login_waits_a_second_for_each_silent_agent() {
  new_agent_home agent_time || return
  start_agents silent macos=silent forwarded=empty || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock" name ms
    macos_agent "$SOCKETS/macos"
    local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/forwarded" "$SSH_LOGIN")
    ln -s "$SOCKETS/silent" "$link"
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/forwarded"
    assert_equals "$(connections silent) $(connections macos)" "1 1"
    for name in silent macos; do
      ms="$(held $name)"
      # The shell starts its second before the agent has the connection.
      assert_greater_than "$ms" 500 "$name: the shell did not wait for a second"
      assert_less_than "$ms" 1700 "$name: the shell waited for more than a second"
    done
  } always {
    stop_agents
  }
}

# The second is for both tries. An agent that hangs up after half of it leaves the other
# half for the next try, and not a new second.
test_second_try_gets_what_is_left_of_the_second() {
  new_agent_home agent_late || return
  start_agents empty late || return
  {
    local link="$SANDBOX/.ssh/ssh_auth_sock"
    ln -s "$SOCKETS/empty" "$link"
    local -a SANDBOX_ENV=(SSH_AUTH_SOCK="$SOCKETS/late")
    assert_equals "$(terminal_agent)" "$link"
    assert_equals "$(readlink "$link")" "$SOCKETS/empty"
    # On a machine that is too busy the first try takes the whole second. No second try
    # comes then, and the agent has no time to report.
    if (( $(connections late) == 2 )); then
      assert_less_than "$(held late)" 800 "the second try got a second of its own"
    else
      skip "the agent was not asked twice: the machine is too busy"
    fi
  } always {
    stop_agents
  }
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
