#!/usr/bin/env zsh
# Test: Zsh aliases

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

# The tests run the aliases in a separate shell with a private HOME and with
# stand-ins for the tools that the aliases call.
#
# Give a test that uses `copy` or `paste` a stand-in for pbcopy and pbpaste, or
# it reaches the real clipboard.

readonly ZSH_BIN="${commands[zsh]}"

# More variables for run_line, as NAME=value.
typeset -a RUN_ENV=()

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
# as `reload` does. RUN_OSTYPE selects the platform, RUN_PATH replaces PATH and
# RUN_ENV adds variables.
run_line() {
  env -i HOME="$SANDBOX" TERM=xterm-256color ALIASES="$DOTFILES_DIR/src/zsh/aliases.zsh" \
    PATH="${RUN_PATH:-$STUBS:/usr/bin:/bin:/usr/sbin:/sbin}" "${RUN_ENV[@]}" \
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

test_ls_without_eza_is_colored() {
  new_sandbox ls_color
  make_stubs ls
  local RUN_PATH="$STUBS" RUN_OSTYPE=darwin24
  assert_equals "$(run_line ls)" "ls<-G>"
  # GNU ls has a -G too, which leaves out the group.
  RUN_OSTYPE=linux-gnu
  assert_equals "$(run_line ls)" "ls<--color=auto>"
}

test_lS_lists_the_largest_file_first() {
  [[ -n "${commands[eza]}" ]] || { skip "eza is not installed"; return; }
  new_sandbox size_order
  ln -s "${commands[eza]}" "$STUBS/eza"
  mkdir -p "$SANDBOX/files/directory"
  local entry
  for entry in a_small:100 b_large:900000 c_medium:5000; do
    head -c "${entry#*:}" /dev/zero >"$SANDBOX/files/${entry%:*}"
  done
  local -a names=("${(@f)$(run_line 'lS "$HOME/files"')}")
  names=("${(@)names##* }")
  assert_equals "${(j: :)names}" "directory b_large c_medium a_small"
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

# Record the arguments of curl and wget in $SANDBOX/urls, one line per call.
make_web_stubs() {
  local tool
  for tool in "$@"; do
    print -rl -- "#!$ZSH_BIN -f" 'print -r -- "${0:t} $*" >>"$HOME/urls"' >"$STUBS/$tool"
    chmod +x "$STUBS/$tool"
  done
}

test_web_aliases_ask_for_https() {
  local tool name
  local -a names urls
  for tool in curl wget; do
    new_sandbox "web_$tool"
    make_web_stubs "$tool"
    make_stubs jq
    local RUN_PATH="$STUBS"
    names=("${(@f)$(run_line 'print -rl -- ${(ok)aliases[(R)'"$tool"' *]}')}")
    assert_contains "${(j: :)names}" "ip"
    for name in "${names[@]}"; do
      run_line "$name" >/dev/null
    done
    urls=("${(@f)$(<"$SANDBOX/urls")}")
    assert_equals "${#urls}" "${#names}"
    # curl and wget use plain HTTP when the URL has no scheme.
    urls=("${(@)urls:#* https://*}")
    assert_empty "${(F)urls}" "requests without https"
  done
}

test_ip_leaves_the_system_tool_alone() {
  new_sandbox ip
  make_stubs curl
  local RUN_PATH="$STUBS"
  assert_match "$(run_line ip)" '^curl<.*icanhazip.com>$'
  assert_match "$(run_line myip)" '^curl<.*icanhazip.com>$'
  make_stubs ip
  assert_equals "$(run_line 'ip addr')" "ip<addr>"
  assert_match "$(run_line myip)" '^curl<.*icanhazip.com>$'
}

# Print the tools that aliases need although they are not in PATH.
readonly MISSING_TOOLS='
  for name in ${(k)aliases}; do
    words=(${(z)aliases[$name]})
    [[ $words[1] == command ]] && shift words
    tool=${(e)words[1]}
    whence -- $tool >/dev/null || print -r -- "$tool"
  done'

test_aliases_for_optional_tools_need_the_tool() {
  new_sandbox optional_tools
  # Tools of the system, tools that every machine here has, and our own commands.
  local -a expected=(
    base64 curl date find git grep hostname ifconfig ipconfig lsof man md5 netstat pip3 ps
    python3 rm shasum top vm_stat
    kubectl nvim tmux tmuxinator vim
    censor-env myip serve theme
  )
  local -a tools
  local RUN_PATH="$SANDBOX/nothing" RUN_OSTYPE
  local -a RUN_ENV=(DOTFILES="$DOTFILES_DIR")
  for RUN_OSTYPE in darwin24 linux-gnu; do
    tools=(${(fu)"$(run_line "$MISSING_TOOLS")"})
    tools=(${tools:|expected})
    assert_empty "$tools" "aliases for tools that may be missing ($RUN_OSTYPE)"
  done

  make_stubs bat eza ghc ghci python2 speedtest-cli
  RUN_PATH="$STUBS"
  assert_equals "$(run_line 'speedtest --simple')" "speedtest-cli<--simple>"
  assert_equals "$(run_line haskell)" "ghci"
  assert_equals "$(run_line 'haskellcc "a b.hs"')" "ghc<a b.hs>"
  assert_equals "$(run_line 'py2 -V')" "python2<-V>"
  assert_match "$(run_line 'c file')" '^bat<.*><file>$'
  assert_match "$(run_line 'lh dir')" '^eza<.*><dir>$'
}

test_pandoc_uses_the_highlighting_flag_that_it_knows() {
  new_sandbox pandoc
  local RUN_PATH="$STUBS"
  # A stand-in for pandoc that has the given line in its help text.
  make_pandoc() {
    print -rl -- "#!$ZSH_BIN -f" "[[ \"\$1\" == --help ]] && { print -r -- '  $1'; exit }" \
      'printf "<%s>" "$@"' >"$STUBS/pandoc"
    chmod +x "$STUBS/pandoc"
  }
  make_pandoc '--listings[=true|false]'
  assert_equals "$(run_line 'md2pdf "a b.pdf" a.md')" \
    "<--wrap=none><--listings><--pdf-engine=xelatex><-o><a b.pdf><a.md>"
  make_pandoc '--syntax-highlighting=none|default|idiomatic|<stylename>|<themepath>'
  assert_equals "$(run_line 'md2pdf "a b.pdf" a.md')" \
    "<--wrap=none><--syntax-highlighting=idiomatic><--pdf-engine=xelatex><-o><a b.pdf><a.md>"
  unfunction make_pandoc
}

test_installed_pandoc_accepts_the_flags() {
  [[ -n "${commands[pandoc]}" ]] || { skip "pandoc is not installed"; return; }
  new_sandbox pandoc_installed
  ln -s "${commands[pandoc]}" "$STUBS/pandoc"
  local output
  output="$(run_line 'print -rl -- "~~~python" "x = 1" "~~~" | pandoc -t latex')"
  assert_contains "$output" 'begin{lstlisting}'
  assert_empty "$(<"$SANDBOX/stderr")"
}

test_checksum_aliases_only_fill_in_for_missing_tools() {
  new_sandbox checksums
  make_stubs md5 shasum
  local RUN_PATH="$STUBS" RUN_OSTYPE=darwin24
  assert_equals "$(run_line 'md5sum "a b"')" "md5<a b>"
  assert_equals "$(run_line 'sha1sum "a b"')" "shasum<-a><1><a b>"
  assert_equals "$(run_line 'sha256sum "a b"')" "shasum<-a><256><a b>"
  make_stubs md5sum sha1sum sha256sum
  assert_equals "$(run_line 'md5sum -c "a b"')" "md5sum<-c><a b>"
  assert_equals "$(run_line 'sha1sum -c "a b"')" "sha1sum<-c><a b>"
  assert_equals "$(run_line 'sha256sum -c "a b"')" "sha256sum<-c><a b>"
}

test_clipboard_commands_fit_the_machine() {
  new_sandbox clipboard
  local RUN_PATH="$STUBS"
  local -a RUN_ENV
  local defined='print -r -- "$+aliases[copy] $+aliases[copyfile] $+functions[paste]"'
  print -rn -- text >"$SANDBOX/a file"

  make_stubs paste xclip xsel wl-copy wl-paste
  assert_equals "$(run_line "$defined")" "0 0 0" "a clipboard command without a display"

  RUN_ENV=(DISPLAY=:0)
  assert_equals "$(run_line copy)" "xclip<-i><-selection><clipboard>"
  assert_equals "$(run_line paste)" "xclip<-o><-selection><clipboard>"
  rm "$STUBS/xclip"
  assert_equals "$(run_line copy)" "xsel<-i><-b>"
  assert_equals "$(run_line paste)" "xsel<-o><-b>"
  RUN_ENV=(DISPLAY=:0 WAYLAND_DISPLAY=wayland-0)
  assert_equals "$(run_line copy)" "wl-copy"
  assert_equals "$(run_line paste)" "wl-paste<--no-newline>"

  RUN_ENV=()
  make_stubs pbpaste
  print -rl -- "#!$ZSH_BIN -f" 'IFS= read -rd "" text; print -r -- "pbcopy($text)"' \
    >"$STUBS/pbcopy"
  chmod +x "$STUBS/pbcopy"
  assert_equals "$(run_line 'copyfile "$HOME/a file"')" "pbcopy(text)"
  assert_equals "$(run_line paste)" "pbpaste"
  # With arguments, paste is the tool that joins files.
  assert_equals "$(run_line 'paste -sd, -')" "paste<-sd,><->"
}

# Set up repositories for run_line: $SANDBOX/repo, on main, and its remote.
new_repository() {
  new_sandbox "$1"
  ln -s "${commands[git]}" "$STUBS/git"
  RUN_ENV=(
    GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
    GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.invalid
    GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.invalid
  )
  run_line 'cd $HOME && git -c init.defaultBranch=main init -q --bare remote.git &&
    git -c init.defaultBranch=main init -q repo && cd repo &&
    git commit -q --allow-empty -m "Start" && git remote add origin ../remote.git &&
    git push -q -u origin main' || fail "no repository: $(<"$SANDBOX/stderr")"
}

test_gfresh_deletes_only_merged_branches() {
  local -a RUN_ENV
  new_repository gfresh
  run_line 'cd $HOME/repo && git branch feature/main-menu && git branch "it'\''s-merged" &&
    git worktree add -q ../worktree -b a-worktree && git switch -q -c unmerged &&
    git commit -q --allow-empty -m "Not merged"' >/dev/null
  assert_success $? "$(<"$SANDBOX/stderr")"

  run_line 'cd $HOME/repo && gfresh' >/dev/null
  assert_failure $? "the status hides a branch that git did not delete"
  assert_contains "$(<"$SANDBOX/stderr")" "'a-worktree'"
  assert_equals "$(run_line 'cd $HOME/repo && git branch --format="%(HEAD)%(refname:short)"')" \
    $' a-worktree\n*main\n unmerged'
}

test_gfresh_succeeds_without_merged_branches() {
  local -a RUN_ENV
  new_repository gfresh_nothing
  # Like GNU xargs: runs the command once even without input, unless -r is given.
  print -rl -- "#!$ZSH_BIN -f" 'while [[ "$1" == -* ]]; do' \
    '  case "$1" in -r) no_run=1; shift ;; -n) shift 2 ;; *) shift ;; esac' 'done' \
    'items=(${(f)"$(cat)"})' '(( $#items || no_run )) || exec "$@"' \
    'for item in $items; do "$@" $item; done' >"$STUBS/xargs"
  chmod +x "$STUBS/xargs"
  run_line 'cd $HOME/repo && gfresh' >/dev/null
  assert_success $? "$(<"$SANDBOX/stderr")"
}

test_gunwip_undoes_only_a_wip_commit() {
  local -a RUN_ENV
  new_repository gunwip
  local subject
  for subject in "Add WIP docs" "WIPE the cache"; do
    assert_equals "$(run_line "cd \$HOME/repo && git commit -q --allow-empty -m '$subject' &&
      { gunwip; git log -1 --format=%s }")" "$subject" "gunwip undid a normal commit"
  done
  run_line 'cd $HOME/repo && print work >file && gwip' >/dev/null
  assert_success $? "$(<"$SANDBOX/stderr")"
  assert_equals "$(run_line 'cd $HOME/repo && git log -1 --format=%s')" "WIP: work in progress"
  assert_equals "$(run_line 'cd $HOME/repo && { gunwip; git log -1 --format=%s; git status -s }')" \
    $'WIPE the cache\n?? file'
}

# Run emptytrash with an answer, in a copy that looks for the system directories
# in the sandbox. The stand-in for sudo refuses to touch anything outside it.
run_emptytrash() {
  print -rl -- "#!$ZSH_BIN -f" 'for arg in "$@"; do' \
    '  [[ "$arg" != /* || "$arg" == "$HOME"/* ]] || { print -r -- "outside: $arg"; exit 1 }' \
    'done' '"$@"' >"$STUBS/sudo"
  chmod +x "$STUBS/sudo"
  run_line "answer=$1"'
    body=${functions[emptytrash]//\/private\/var\/log\/asl/$HOME\/asl}
    functions[emptytrash]=${body//\/Volumes/$HOME\/Volumes}
    print -r -- $answer | emptytrash'
}

test_emptytrash_removes_the_contents() {
  new_sandbox emptytrash
  mkdir -p "$SANDBOX"/{asl,Volumes/disk/.Trashes/501,.Trash/directory}
  touch "$SANDBOX"/.Trash/{.hidden,"a file",directory/file} "$SANDBOX"/asl/{old.asl,StoreData}
  assert_contains "$(run_emptytrash yes)" "Trash emptied."
  assert_empty "$(<"$SANDBOX/stderr")"
  assert_directory_exists "$SANDBOX/.Trash" "the trash directory itself is gone"
  assert_empty "$(ls -A "$SANDBOX/.Trash")"
  assert_equals "$(ls -A "$SANDBOX/asl")" "StoreData"
  assert_empty "$(ls -A "$SANDBOX/Volumes/disk")"
}

test_emptytrash_works_without_logs_and_volumes() {
  new_sandbox emptytrash_nothing
  mkdir -p "$SANDBOX"/{asl,Volumes,.Trash}
  local output
  output="$(run_emptytrash yes)"
  assert_contains "$output" "Trash emptied."
  assert_not_contains "$output" "outside:"
  assert_empty "$(<"$SANDBOX/stderr")"
}

test_emptytrash_needs_a_yes() {
  new_sandbox emptytrash_cancelled
  mkdir -p "$SANDBOX/.Trash"
  touch "$SANDBOX/.Trash/file"
  assert_contains "$(run_emptytrash y)" "Operation cancelled."
  assert_file_exists "$SANDBOX/.Trash/file"
}

# Run a command line in a directory below the sandbox. Prints its output, with
# "status <n>" after it, and leaves the messages in $SANDBOX/stderr.
run_line_in() {
  run_line "cd -- \$HOME/${(q)1} && { $2; print -r -- \"status \$?\" }"
}

test_share_publishes_a_directory_and_says_so() {
  new_sandbox share
  make_stubs python3
  mkdir -p "$SANDBOX/a project"
  assert_equals "$(run_line_in "a project" share)" $'python3<-m><http.server><8000>\nstatus 0'
  assert_contains "$(<"$SANDBOX/stderr")" "a project"
  assert_contains "$(<"$SANDBOX/stderr")" "network"
  assert_equals "$(run_line_in "a project" 'share 9000')" \
    $'python3<-m><http.server><9000>\nstatus 0'
}

test_share_refuses_secrets() {
  new_sandbox share_secrets
  make_stubs python3
  local directory
  mkdir -p "$SANDBOX"/{keys/.ssh,variables,local,zsh}
  touch "$SANDBOX"/{variables/.env,local/.env.local,zsh/.env.zsh}
  # A link to the home directory publishes it as well.
  ln -s "$SANDBOX" "$SANDBOX/link"
  for directory in keys variables local zsh . .. link; do
    assert_equals "$(run_line_in "$directory" share)" "status 1" "$directory"
    assert_contains "$(<"$SANDBOX/stderr")" "share --force" "$directory"
  done
  assert_equals "$(run_line_in keys 'share --force')" $'python3<-m><http.server><8000>\nstatus 0'
  assert_equals "$(run_line_in keys 'share --force 9000')" \
    $'python3<-m><http.server><9000>\nstatus 0'
}

test_update_aliases_run_the_update_script_only() {
  new_sandbox update
  mkdir -p "$SANDBOX/dotfiles/src/setup"
  make_stubs pip3 npm update.sh
  mv "$STUBS/update.sh" "$SANDBOX/dotfiles/src/setup/update.sh"
  local name
  for name in update updateall update-dotfiles; do
    assert_equals "$(run_line "DOTFILES=\$HOME/dotfiles; $name --dry-run")" "update.sh<--dry-run>" \
      "$name"
  done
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

test_readme_examples_are_the_real_aliases() {
  new_sandbox readme
  make_stubs eza nvim
  local -a examples=("${(@M)${(@f)$(<"$DOTFILES_DIR/src/zsh/README.md")}:#alias *}")
  assert_greater_than "${#examples}" 0 || return
  local example name
  for example in "${examples[@]}"; do
    name="${${example#alias }%%=*}"
    assert_equals "$(run_line "print -r -- \"\$aliases[$name]\"")" \
      "$(run_line "unalias -a; $example; print -r -- \"\$aliases[$name]\"")" "alias $name"
  done
}

run_test_functions
run_tests
