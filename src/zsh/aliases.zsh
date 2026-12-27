# ZSH Aliases Configuration
# Provides command shortcuts and enhancements for common operations
# Style Guide: https://google.github.io/styleguide/shellguide.html
#
# Categories:
#   - Editor: Quick access to configuration files
#   - File Management: Enhanced ls/tree with eza fallback
#   - Tmux: Session management shortcuts
#   - Git: Version control workflows
#   - System: Package management and utilities
#   - Development: Language-specific tools

# ============================================================================
# Editor Aliases
# ============================================================================

# Use nvim if available, otherwise vim
command -v nvim &>/dev/null && alias vi="nvim" || alias vi="vim"
# Platform-aware code command
if command -v code >/dev/null 2>&1; then
  alias code="code ."
elif command -v codium >/dev/null 2>&1; then
  alias code="codium ."
fi
alias vimconfig="nvim ~/.config/nvim/init.lua"
alias zshconfig="nvim ~/.zshrc"
alias tmuxconfig="nvim ~/.tmux.conf"

# File Management

# Enhanced eza-based file listing (with fallback to ls)
if command -v eza >/dev/null 2>&1; then
  alias l='eza --group-directories-first --time-style=relative --git --icons --all --header --long'
  alias ls='eza --group-directories-first'
  alias lt="eza --tree --level=2"
  alias tree="eza --tree"
  alias l1="eza --tree --level=1"
  alias l2="eza --tree --level=2"
  alias l3="eza --tree --level=3"

  # Aliases with icons (use when font issues are resolved)
  alias lsi="eza --group-directories-first --icons"
  alias lli="eza -l --group-directories-first --time-style=relative --icons --git"
  alias lai="eza -la --group-directories-first --time-style=relative --icons --git"

  # Size-aware listings
  alias lh="eza -lah --group-directories-first --time-style=relative --git" # Human readable
  # Largest first (-S is not a sort order in eza)
  alias lS="eza -la -s size -r --group-directories-first --time-style=relative --git"
  alias lt_size="eza --tree --level=2 -s size"
else
  # Fallback to standard ls
  alias l='ls -la'
  if [[ "$OSTYPE" == darwin* ]]; then
    alias ls="ls -G"
  else
    alias ls="ls --color=auto"
  fi
  alias tree="find . -print | sed -e 's;[^/]*/;|____;g;s;____|; |;g'"
fi

# Tmux & Session Management

alias tx="tmuxinator"
alias txs="tmuxinator start"
alias txl="tmuxinator list"
alias txe="tmuxinator edit"
alias txn="tmuxinator new"
# `ranger-cd` exits ranger into the directory it was last in. The `source`
# wrapping is required because cd must run in the parent shell.
ranger-cd() {
  local tempfile
  tempfile=$(mktemp -t ranger-cd.XXXXXX) || return 1
  command ranger --choosedir="$tempfile" "${@:-$PWD}"
  local rc=$?
  if [[ -s $tempfile ]]; then
    local dest
    dest=$(<"$tempfile")
    [[ -d $dest && $dest != "$PWD" ]] && builtin cd -- "$dest"
  fi
  rm -f -- "$tempfile"
  return "$rc"
}
alias rcd="ranger-cd"

# Tmux shortcuts
# keep-sorted start
alias tm="tmux"
alias tma="tmux attach"
alias tmk="tmux kill-session"
alias tml="tmux list-sessions"
alias tmn="tmux new-session"
# keep-sorted end

# Git Workflow

# Git shortcuts and workflows
# keep-sorted start
alias g="git"
alias ga="git add"
alias gaa="git add --all"
alias gb="git branch"
alias gba="git branch -a"
alias gc="git commit"
alias gca="git commit --amend"
alias gcb="git checkout -b"
alias gclean="git clean -fd"
alias gcm="git commit -m"
alias gco="git checkout"
alias gd="git diff"
alias gdc="git diff --cached"
alias gf="git fetch"
alias gl="git log --graph --pretty=format:'%Cred%h%Creset -%C(yellow)%d%Creset %s %Cgreen(%cr) %C(bold blue)<%an>%Creset' --abbrev-commit"
alias gll="git log --graph --pretty=format:'%Cred%h%Creset -%C(yellow)%d%Creset %s %Cgreen(%cr) %C(bold blue)<%an>%Creset' --abbrev-commit --all"
alias glo="git log --oneline --graph --decorate --all"
alias gm="git merge"
alias gp="git push"
alias gpl="git pull"
alias gr="git rebase"
alias greset="git reset --hard HEAD"
alias gri="git rebase -i"
alias gs="git status"
alias gst="git stash"
alias gstp="git stash pop"
alias gundo="git reset --soft HEAD~1"
alias gunwip='[[ "$(git log -1 --format=%s)" == WIP(|[^[:alnum:]]*) ]] && git reset HEAD~1'
alias gwip="git add -A && git commit -m 'WIP: work in progress'"
# keep-sorted end

# Update main and delete the branches that are merged into it. Git refuses to
# delete a branch that is checked out in another worktree, and says so.
unalias gfresh 2>/dev/null
function gfresh {
  git checkout main && git pull || return
  local branch rc=0
  for branch in ${(f)"$(git branch --merged main --format='%(refname:short)')"}; do
    [[ "$branch" == (main|master) ]] || git branch -d -- "$branch" || rc=1
  done
  return $rc
}

# Search & Find Utilities

# Modern search tools with fallbacks
# Use fd if available and executable, otherwise use find. Running it is the test:
# a security agent (Santa) may block a binary that exists. zshrc needs the answer
# too, for fzf, and must not start fd again.
if command -v fd &>/dev/null && fd --version &>/dev/null; then
  _dotfiles_fd_works=1
  alias find-file="fd"
else
  _dotfiles_fd_works=0
  alias find-file="find . -type f -name"
fi
# ripgrep aliases with grep fallback
if command -v rg &>/dev/null; then
  alias find-content="rg"
  alias search="rg -i --pretty --context=3"
  # Project-specific searches
  alias todos="rg -n --no-heading '(TODO|FIX(ME)?|NOTE|HACK|XXX)'"
  alias fixmes="rg -n --no-heading '(FIXME|FIX)'"
  alias notes="rg -n --no-heading '(NOTE|NOTES)'"
  # File type specific searches
  # keep-sorted start
  alias cssgrep="rg --type css"
  alias htmlgrep="rg --type html"
  alias jsgrep="rg --type js"
  alias luagrep="rg --type lua"
  alias mdgrep="rg --type md"
  alias pygrep="rg --type py"
  alias tsgrep="rg --type ts"
  # keep-sorted end
else
  # Fallback to grep
  alias find-content="grep -r"
  alias search="grep -ri --color=auto"
  alias todos="grep -rn 'TODO\|FIXME\|NOTE\|HACK\|XXX'"
  alias fixmes="grep -rn 'FIXME\|FIX'"
  alias notes="grep -rn 'NOTE\|NOTES'"
  alias cssgrep="grep -r --include='*.css'"
  alias htmlgrep="grep -r --include='*.html'"
  alias jsgrep="grep -r --include='*.js'"
  alias luagrep="grep -r --include='*.lua'"
  alias mdgrep="grep -r --include='*.md'"
  alias pygrep="grep -r --include='*.py'"
  alias tsgrep="grep -r --include='*.ts'"
fi

# System Utilities

# Modern replacements (with command checks)
if command -v bat &>/dev/null; then
  alias cat='bat'
  alias c="bat --style=header,grid,numbers"
  alias preview="bat --style=header,grid,numbers --color=always"
fi
command -v colordiff &>/dev/null && alias diff="colordiff"

# Safety aliases (only if trash is available)
command -v trash &>/dev/null && alias rn='trash' # Move files to trash instead of permanent deletion

# System information
alias df='df -H'
alias du='du -ch'
if [[ "$OSTYPE" == darwin* ]]; then
  alias free='vm_stat'
fi
# Only override top if htop is available
command -v htop &>/dev/null && alias top='htop'
# Only override ps if procs is available
command -v procs &>/dev/null && alias ps='procs'

# Public IP address (curl with wget fallback)
if command -v curl &>/dev/null; then
  alias myip="curl -fsS https://icanhazip.com"
elif command -v wget &>/dev/null; then
  alias myip="wget -qO- https://icanhazip.com"
fi
# Linux has a system tool with the name ip, for addresses and routes.
whence -p ip &>/dev/null || alias ip="myip"
if [[ "$OSTYPE" == darwin* ]]; then
  alias localip="ipconfig getifaddr en0 || ipconfig getifaddr en1"
else
  alias localip="hostname -I | awk '{print \$1}'"
fi
alias ips="ifconfig -a | awk '/inet6? /{print \$2}'"
# To get it: brew install speedtest-cli
command -v speedtest-cli &>/dev/null && alias speedtest="speedtest-cli"

# Navigation Shortcuts

# Directory navigation
alias cd..="cd .."
alias ..="cd .."
alias ...="cd ../../"
alias ....="cd ../../../"
alias .....="cd ../../../../"
alias .4="cd ../../../../"
alias .5="cd ../../../../.."

# Quick directory access
# keep-sorted start
alias desktop="cd ~/Desktop"
alias documents="cd ~/Documents"
alias dotfiles='cd $DOTFILES'
alias downloads="cd ~/Downloads"
alias home="cd ~"
alias projects="cd ~/Projects"
# keep-sorted end

# Theme & Appearance

alias dark="theme dark"
alias light="theme light"

# Shell-local theme (for per-pane theming in tmux demos)
# Usage: theme-local day  OR  theme-local moon
theme-local() {
  local settings
  settings="$("$DOTFILES/src/theme/switch-theme.sh" --shell "$@")" || return
  eval "$settings"
  # Tell zshrc not to load the global theme here again. `theme` undoes that.
  typeset -g _dotfiles_theme_version=local
  # From zshrc. This file can also be loaded without it.
  if (( ${+functions[_dotfiles_fzf_color]} )); then _dotfiles_fzf_color; fi
}

# Development Tools

# Programming language shortcuts
command -v ghci &>/dev/null && alias haskell="ghci"
command -v ghc &>/dev/null && alias haskellcc="ghc"
alias py="python3"
command -v python2 &>/dev/null && alias py2="python2"
alias pip="pip3"

# Docker shortcuts
if command -v docker &>/dev/null; then
  # keep-sorted start
  alias d="docker"
  alias dc="docker-compose"
  alias dclean="docker system prune -af"
  alias dex="docker exec -it"
  alias di="docker images"
  alias dlog="docker logs"
  alias dps="docker ps"
  # xargs -r: `docker stop` without a container is an error
  alias dstop='docker ps -q 2>/dev/null | xargs -r docker stop'
  # keep-sorted end

  # Function to safely run docker commands only when daemon is running
  docker_safe() {
    if docker info &>/dev/null; then
      docker "$@"
    else
      echo "Docker daemon is not running. Start Docker or Colima first."
      return 1
    fi
  }
fi

# Kubernetes shortcuts
# keep-sorted start
alias k="kubectl"
alias kdesc="kubectl describe"
alias kexec="kubectl exec -it"
alias kgd="kubectl get deployments"
alias kgp="kubectl get pods"
alias kgs="kubectl get services"
alias klogs="kubectl logs"
# keep-sorted end

# Document Processing

unalias pandoc 2>/dev/null
if command -v pandoc &>/dev/null; then
  # keep-sorted start
  alias md2docx="pandoc -o"
  alias md2html="pandoc -t html5 -o"
  alias md2pdf="pandoc --pdf-engine=xelatex -o"
  # keep-sorted end

  # Use the LaTeX listings package for code in PDFs. pandoc 3.8 has a new flag for
  # that and warns about the old one, which is all that older versions know.
  function pandoc {
    local highlighting=--listings
    if [[ "$(command pandoc --help)" == *--syntax-highlighting* ]]; then
      highlighting=--syntax-highlighting=idiomatic
    fi
    command pandoc --wrap=none "$highlighting" "$@"
  }
fi

# Cleanup & Maintenance

# Safer cleanup with confirmation
cleanup() {
  echo "This will delete all .DS_Store and .pyc files recursively from current directory."
  echo -n "Are you sure? [y/N] "
  read -r response
  if [[ "$response" =~ ^[Yy]$ ]]; then
    find . -type f -name '*.DS_Store' -delete
    find . -type f -name '*.pyc' -delete
    echo "Cleanup complete."
  else
    echo "Cleanup cancelled."
  fi
}

# Safer trash emptying function with confirmation
emptytrash() {
  echo "WARNING: This will permanently delete:"
  echo "  - All items in Trash"
  echo "  - System trash folders"
  echo "  - ASL log files"
  echo -n "Are you ABSOLUTELY sure? Type 'yes' to confirm: "
  read -r response
  if [[ "$response" == "yes" ]]; then
    # Empty the directory and keep it. find has no limit on the number of files.
    [[ -d ~/.Trash ]] && sudo find ~/.Trash -mindepth 1 -print -delete
    # Only clear Trashes on mounted volumes if they exist
    local volume
    for volume in /Volumes/*(N); do
      if [[ -d "$volume/.Trashes" ]]; then
        sudo rm -rfv "$volume/.Trashes"
      fi
    done
    # (N): without it, zsh stops here when there are no logs
    local -a logs=(/private/var/log/asl/*.asl(N))
    (( ${#logs} )) && sudo rm -rfv "${logs[@]}" 2>/dev/null
    echo "Trash emptied."
  else
    echo "Operation cancelled."
  fi
}
alias zreset="source ~/.zshrc && clear"
alias reload="source ~/.zshrc"

# System maintenance
alias update='$DOTFILES/src/setup/update.sh' # Update packages and plugins
alias updateall='update' # The same: update.sh covers npm, and leaves pip packages alone
alias update-dotfiles='update' # The same: it updates the dotfiles and everything else
alias dotfiles-setup='$DOTFILES/src/setup/install.sh'           # Re-run setup
alias dotfiles-symlinks='$DOTFILES/src/setup/symlinks.sh'     # Re-create symlinks
alias dotfiles-install='$DOTFILES/src/setup/install.sh --full'  # Full installation
alias dotfiles-core='$DOTFILES/src/setup/install.sh --core'     # Core packages only
alias dotfiles-test='$DOTFILES/test/runner.zsh'               # Run dotfiles test suite
alias dotfiles-test-debug='$DOTFILES/test/runner.zsh --debug' # Run tests with debug output

# Monitoring & Diagnostics

# Process monitoring
# `command` skips the aliases and functions that replace top, ps and du with tools
# that take other flags.
alias psg='command ps aux | grep'

# Disk usage (GNU du uses --max-depth, macOS du uses -d)
if [[ "$OSTYPE" == darwin* ]]; then
  alias cpu='command top -o cpu'
  alias mem='command top -o mem'
  alias disk='command du -h -d 1 | sort -hr'
  alias biggest='command du -h -d 1 | sort -hr | head -20'
else
  alias disk='command du -h --max-depth=1 | sort -hr'
  alias biggest='command du -h --max-depth=1 | sort -hr | head -20'
fi

# Port monitoring (different flags per platform)
if [[ "$OSTYPE" == darwin* ]]; then
  alias ports='netstat -an -ptcp'
else
  alias ports='netstat -tulanp'
fi
alias listening='lsof -i -P | grep LISTEN'

# Productivity Shortcuts

# Quick edits
alias gitconfig="nvim ~/.gitconfig"
alias sshconfig="nvim ~/.ssh/config"
alias alacrittyconfig='nvim $DOTFILES/src/alacritty.toml'
alias weztermconfig='nvim $DOTFILES/src/wezterm/wezterm.lua'
alias ripgrepconfig='nvim $DOTFILES/src/ripgreprc'

# Neovim plugin management
alias nvim-update="nvim --headless '+Lazy! sync' +qa"       # Update all Neovim plugins
alias nvim-plugins="nvim '+Lazy'"                           # Open Lazy plugin manager
alias nvim-health="nvim '+checkhealth'"                     # Check Neovim health
# Remove what Neovim can download or build again. Undo history, scratch notes and
# sessions are in ~/.local/share/nvim too, and stay.
alias nvim-clean='rm -rf ~/.cache/nvim ~/.local/share/nvim/lazy ~/.local/share/nvim/mason'

# Time savers
alias h="history"
alias j="jobs"
alias path='print -l $path'
alias now='date +"%T"'
alias nowtime=now
alias nowdate='date +"%d-%m-%Y"'

# Fun utilities
alias weather='curl -fsS https://wttr.in'
alias moon='curl -fsS https://wttr.in/Moon'
alias crypto='curl -fsS https://rate.sx'
alias chuck='curl -s https://api.chucknorris.io/jokes/random | jq -r .value'

# Environment and debugging
alias envs='censor-env'          # Print env vars with secrets censored
alias envsc='censor-env --copy'  # Same but copy to clipboard

# Power User Shortcuts

# Quick server. The serve function is in zshrc.
alias serve8000="serve 8000"
alias serve3000="serve 3000"

# Clipboard: the commands of this machine, chosen like copy-command in tmux.conf
if command -v pbcopy &>/dev/null; then
  alias copy="pbcopy"
  _clipboard_paste=(pbpaste)
elif [[ -n "$WAYLAND_DISPLAY" ]] && command -v wl-copy &>/dev/null; then
  alias copy="wl-copy"
  _clipboard_paste=(wl-paste --no-newline)
elif [[ -n "$DISPLAY" ]] && command -v xclip &>/dev/null; then
  alias copy="xclip -i -selection clipboard"
  _clipboard_paste=(xclip -o -selection clipboard)
elif [[ -n "$DISPLAY" ]] && command -v xsel &>/dev/null; then
  alias copy="xsel -i -b"
  _clipboard_paste=(xsel -o -b)
else
  _clipboard_paste=()
fi
unalias paste 2>/dev/null
if (( ${#_clipboard_paste} )); then
  alias copyfile="copy <"
  # With arguments, paste is the system tool that joins files.
  function paste {
    if (( $# )); then command paste "$@"; else "${_clipboard_paste[@]}"; fi
  }
fi

# URL encoding/decoding
alias urlencode='python3 -c "import sys, urllib.parse as ul; print(ul.quote_plus(sys.argv[1]))"'
alias urldecode='python3 -c "import sys, urllib.parse as ul; print(ul.unquote_plus(sys.argv[1]))"'

# Base64 encoding/decoding
alias b64encode='base64'
if [[ "$OSTYPE" == darwin* ]]; then
  alias b64decode='base64 -D'
else
  alias b64decode='base64 -d'
fi

# JSON formatting
alias json='python3 -m json.tool'
alias jsonpp='python3 -m json.tool'

# Hash utilities, for a macOS version that does not have them
if [[ "$OSTYPE" == darwin* ]]; then
  whence -p md5sum &>/dev/null || alias md5sum='md5'
  whence -p sha1sum &>/dev/null || alias sha1sum='shasum -a 1'
  whence -p sha256sum &>/dev/null || alias sha256sum='shasum -a 256'
fi

# Security & Permissions

# Fix common permission issues
alias fix-permissions="find . -type f -exec chmod 644 {} \; && find . -type d -exec chmod 755 {} \;"
# Directories need their execute bit, and sockets and symlinks are left alone.
unalias fix-ssh 2>/dev/null
function fix-ssh {
  chmod 700 ~/.ssh ~/.ssh/*(/N) || return
  local -a files=(~/.ssh/*(.N)) public=(~/.ssh/*.pub(.N))
  (( ${#files} )) && chmod 600 "${files[@]}"
  (( ${#public} )) && chmod 644 "${public[@]}"
  return 0
}

# Modern Utilities

# Quick file sharing: serve this directory to the whole network.
# Usage: share [--force] [port]
unalias share 2>/dev/null
function share {
  local force=0 here="${${PWD:A}%/}"
  [[ "$1" == --force ]] && { force=1; shift }
  local -a exposed=(.ssh(N) .env(N) .env.*(N))
  [[ "${HOME:A}/" == "$here"/* ]] && exposed=("your home directory" "${exposed[@]}")
  if (( ${#exposed} && ! force )); then
    print -ru2 -- "share: everyone on the network could read ${(j:, :)exposed}." \
      "If you want that, run: share --force"
    return 1
  fi
  print -ru2 -- "Everyone on the network can read ${here:-/} until you press Ctrl-C."
  python3 -m http.server "${1:-8000}"
}

# Lazy git - interactive git UI (only if available)
command -v lazygit &>/dev/null && alias lg="lazygit"

# duf and dust take other flags than df and du. Use them for a plain listing, and
# the system tool when there is a flag. (`function` keeps this file loadable where
# df and du are aliases, as they are after the section above.)
if command -v duf &>/dev/null; then
  unalias df 2>/dev/null
  function df {
    if [[ "${1:-}" == -* ]]; then command df "$@"; else duf "$@"; fi
  }
fi
if command -v dust &>/dev/null; then
  unalias du 2>/dev/null
  function du {
    if [[ "${1:-}" == -* ]]; then command du "$@"; else dust "$@"; fi
  }
fi

# Better ping with gping if available
if command -v gping &>/dev/null; then
  alias ping='gping'
fi
