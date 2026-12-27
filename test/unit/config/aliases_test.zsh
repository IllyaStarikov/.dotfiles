#!/usr/bin/env zsh
# Test: Zsh aliases

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

# The tests run the aliases in a separate shell with a private HOME and with
# stand-ins for the tools that the aliases call.

readonly ZSH_BIN="${commands[zsh]}"

# Create a home directory. Sets SANDBOX, the home, and STUBS, a directory that
# comes first in PATH.
new_sandbox() {
  SANDBOX="$TEST_TMP_DIR/aliases/$1"
  STUBS="$SANDBOX/stubs"
  rm -rf "$SANDBOX"
  mkdir -p "$STUBS"
  print -r -- 'source "$ALIASES" && source "$ALIASES" && eval "$1"' >"$SANDBOX/run.zsh"
}

# Create commands that print their name and one <argument> per argument.
make_stubs() {
  local name
  for name in "$@"; do
    print -rl -- "#!$ZSH_BIN -f" 'print -r -- "${0:t}$( (( $# )) && printf "<%s>" "$@" )"' \
      >"$STUBS/$name"
    chmod +x "$STUBS/$name"
  done
}

# Run a command line the way the prompt would, after loading aliases.zsh twice,
# as `reload` does. RUN_OSTYPE selects the platform.
run_line() {
  env -i HOME="$SANDBOX" TERM=xterm-256color ALIASES="$DOTFILES_DIR/src/zsh/aliases.zsh" \
    PATH="$STUBS:/usr/bin:/bin:/usr/sbin:/sbin" \
    "$ZSH_BIN" -f -o globdots -c 'OSTYPE="$1"; source "$2" "$3"' \
    zsh "${RUN_OSTYPE:-$OSTYPE}" "$SANDBOX/run.zsh" "$1" 2>"$SANDBOX/stderr" </dev/null
}

test_git_aliases_run_the_git_command_they_stand_for() {
  new_sandbox git
  make_stubs git
  local entry
  for entry in 'g status:<status>' 'gs:<status>' 'ga "a b":<add><a b>' 'gc:<commit>' \
    'gcm "a b":<commit><-m><a b>' 'gd:<diff>' 'gp:<push>' 'gpl:<pull>' \
    'gco main:<checkout><main>'; do
    assert_equals "$(run_line "${entry%%:*}")" "git${entry#*:}" "${entry%%:*}"
  done
}

test_listing_aliases_use_eza_or_else_ls() {
  new_sandbox listing
  make_stubs ls
  assert_match "$(run_line 'l "a b"')" '^ls<.*<-la><a b>$'
  make_stubs eza
  assert_match "$(run_line 'ls "a b"')" '^eza<.*<a b>$'
  assert_match "$(run_line 'l "a b"')" '^eza<.*<--all>.*<--long><a b>$'
}

test_disk_and_process_aliases_use_the_system_tools() {
  new_sandbox system_tools
  make_stubs du df ps top dust duf procs htop

  local RUN_OSTYPE=darwin24
  assert_equals "$(run_line disk)" "du<-h><-d><1>"
  assert_equals "$(run_line biggest)" "du<-h><-d><1>"
  assert_equals "$(run_line cpu)" "top<-o><cpu>"
  assert_equals "$(run_line mem)" "top<-o><mem>"
  assert_equals "$(run_line 'psg aux')" "ps<aux>"

  RUN_OSTYPE=linux-gnu
  assert_equals "$(run_line disk)" "du<-h><--max-depth=1>"
  assert_equals "$(run_line biggest)" "du<-h><--max-depth=1>"
}

test_du_and_df_with_flags_run_the_system_tools() {
  new_sandbox du_df
  make_stubs du df dust duf
  assert_equals "$(run_line 'du -sh "a b"')" "du<-sh><a b>"
  assert_equals "$(run_line 'df -h')" "df<-h>"
  assert_equals "$(run_line 'du "a b"')" "dust<a b>"
  assert_equals "$(run_line df)" "duf"
}

test_du_and_df_without_the_modern_tools() {
  new_sandbox du_df_plain
  make_stubs du df
  assert_equals "$(run_line 'du dir')" "du<-ch><dir>"
  assert_equals "$(run_line df)" "df<-H>"
}

test_path_prints_one_entry_per_line() {
  new_sandbox path
  assert_equals "$(run_line path)" "$STUBS"$'\n/usr/bin\n/bin\n/usr/sbin\n/sbin'
}

test_ips_prints_only_addresses() {
  new_sandbox ips
  make_stubs ifconfig
  print -rl -- "#!$ZSH_BIN -f" "print -r -- 'lo0: flags=8049<UP> mtu 16384" \
    '	inet 127.0.0.1 netmask 0xff000000' \
    '	inet6 ::1 prefixlen 128' \
    "	ether 00:00:5e:00:53:01'" >"$STUBS/ifconfig"
  assert_equals "$(run_line ips)" $'127.0.0.1\n::1'
  assert_empty "$(<"$SANDBOX/stderr")"
}

test_updateall_runs_the_update_script_only() {
  new_sandbox updateall
  mkdir -p "$SANDBOX/dotfiles/src/setup"
  make_stubs pip3 npm update.sh
  mv "$STUBS/update.sh" "$SANDBOX/dotfiles/src/setup/update.sh"
  assert_equals "$(run_line 'DOTFILES=$HOME/dotfiles; updateall')" "update.sh"
}

test_dstop_stops_every_running_container() {
  new_sandbox dstop
  # `docker ps -q` prints the ids; `docker stop` prints what it received.
  print -rl -- "#!$ZSH_BIN -f" 'case "$1" in' '  ps) print -rn -- "$DOCKER_IDS" ;;' \
    '  *) printf "<%s>" "$@" ;;' 'esac' >"$STUBS/docker"
  chmod +x "$STUBS/docker"

  assert_equals "$(run_line 'export DOCKER_IDS=$'\''abc\ndef\n'\''; dstop')" "<stop><abc><def>"
  assert_equals "$(run_line 'export DOCKER_IDS=; dstop')" "" "docker stop ran without a container"
}

test_nvim_clean_keeps_user_data() {
  new_sandbox nvim_clean
  local data="$SANDBOX/.local/share/nvim" state="$SANDBOX/.local/state/nvim" dir
  local -a kept=("$data"/{undo,scratch,sessions} "$state"/{shada,swap})
  local -a removed=("$data"/{lazy,mason} "$SANDBOX/.cache/nvim")
  mkdir -p "${kept[@]}" "${removed[@]}"
  run_line nvim-clean
  for dir in "${kept[@]}"; do
    assert_directory_exists "$dir"
  done
  for dir in "${removed[@]}"; do
    [[ ! -e "$dir" ]] || fail "$dir was not removed"
  done
}

test_fix_ssh_leaves_directories_usable() {
  new_sandbox fix_ssh
  local ssh="$SANDBOX/.ssh"
  mkdir -p "$ssh/agent"
  touch "$ssh"/{config,id_x,id_x.pub}
  chmod 755 "$ssh" "$ssh/agent"
  chmod 666 "$ssh"/{config,id_x,id_x.pub}
  ln -s /nonexistent/agent.sock "$ssh/ssh_auth_sock"

  run_line fix-ssh
  assert_success $?
  assert_empty "$(<"$SANDBOX/stderr")"
  zmodload -F zsh/stat b:zstat
  local entry
  for entry in .:700 agent:700 config:600 id_x:600 id_x.pub:644; do
    assert_equals "$(printf '%o' $(( $(zstat +mode "$ssh/${entry%:*}") & 8#777 )))" "${entry#*:}" \
      "mode of .ssh/${entry%:*}"
  done
}

run_test_functions
run_tests
