# Zsh Shell Configuration

Fast, modern shell setup that starts in about 0.1 s, using Zinit and Starship.

## Files

- `zshrc` - Main configuration with plugins
- `zshenv` - Environment variables, also for scripts
- `aliases.zsh` - Command aliases and small functions
- `completion-fix.zsh` - Keeps completion and suggestions working after a failed command.
  `Ctrl-X r` resets the line editor by hand.
- `completions/` - Tab completion for the commands in `src/scripts` and `src/setup`

The prompt comes from the Starship template in `src/theme/templates`.

## Key Features

- **About 0.1 s startup** with Zinit turbo mode (`hyperfine 'zsh -ic exit'` on an M1 Max,
  with a warm cache)
- **4 essential plugins** (syntax highlighting, autosuggestions, completions, zsh-z)
- **Vi mode** with cursor-shape feedback (beam = insert, block = normal) and a
  yellow `❮` prompt symbol in normal mode
- **Multiline editing**: `Ctrl-X Ctrl-E` opens the buffer in `$EDITOR` from
  either mode (`ESC v` also works); `Ctrl-Q` (push-line-or-edit) stashes the
  line — or, at a PS2 continuation prompt, pulls the whole construct back into
  one editable buffer. Flow control is disabled (`NO_FLOW_CONTROL`) so
  `Ctrl-S`/`Ctrl-Q` reach the line editor.
- **Editing keys** in both vi modes: Home, End, Delete, and Option or Ctrl with an
  arrow to move by word. In insert mode also `Option-B`/`Option-F` (move by word),
  `Option-Backspace`/`Option-D` (delete a word) and `Ctrl-P`/`Ctrl-N` (history).
- **Smart completions** with caching
- **fzf pickers**: `Ctrl-R` fuzzy history, `Ctrl-T` fuzzy file insert,
  `ESC c` fuzzy cd — all backed by `fd` (honors .gitignore). `~/.zshrc.local` and the
  work config load later and can replace the `FZF_*` settings.
- **History** is shared by all shells. A command typed after a space is left out, so
  start the line with one when it contains a secret.
- **Theme switches** reach every open shell at its next prompt (`bat`, `delta`, fzf and
  the suggestion color). A shell that ran `theme-local` keeps its own theme until you run
  `theme` in it.
- **One ssh agent path**: `~/.ssh/ssh_auth_sock` links to the agent of the newest
  terminal, so old tmux panes keep working. A script with its own agent keeps that one.
- **Go tools**: the commands that `go install` builds are the last ones in `PATH`, for
  scripts too. They are in `~/go/bin`, or where `GOBIN` or `GOPATH` says. Set those in
  `~/.env.zsh`, which `zshenv` reads first.
- **Starship prompt** with git integration

## Plugin Management

```zsh
# Zinit with turbo mode (deferred plugins load after prompt)
zinit light zsh-users/zsh-completions          # Immediate (for first tab)
zinit wait lucid for fast-syntax-highlighting   # Deferred
zinit wait lucid for zsh-autosuggestions        # Deferred
zinit light agkozak/zsh-z                      # Deferred
# No OMZ plugins — curated aliases in aliases.zsh instead
```

The first interactive shell installs Zinit. A directory that an interrupted install left
behind is renamed to `~/.local/share/zinit/zinit.git.incomplete.*`; you can delete it.

## Common Aliases

```zsh
# Navigation
alias ..="cd .."
alias ls="eza --group-directories-first"

# Git
alias gs="git status"
alias gc="git commit"
alias gp="git push"

# Development
alias vi="nvim"
alias py="python3"
```

- Most aliases for an optional tool exist only when the tool is installed. Open a new
  shell after you install one.
- `du` and `df` run `dust` and `duf`, or the system tool when the first argument is a flag.
- `paste` prints the clipboard, or is the system tool when it has arguments.
- `copy`, `paste` and `copyfile` use `pbcopy` on macOS, and `wl-copy`, `xclip` or `xsel` on
  a Linux desktop.
- `serve [port]` publishes the current directory over HTTP to this computer only.
  `share [port]` publishes it to the whole network. It refuses the home directory and a
  directory with `.ssh` or `.env` files, unless you add `--force`.
- `ip` prints the public address only where the system has no `ip` tool. `myip` always does.

## Performance Tips

- Use `zinit wait` for deferred loading
- Measure with `hyperfine 'zsh -ic exit'`, and profile with `zmodload zsh/zprof` at the top
  of `zshrc` and `zprof` at the end
- Clear widget conflicts before Starship init
- Load `<tool> init` output through `_zsh_cache_source`. The cache file is named after
  the tool's real path and its arguments, so an upgrade or a changed flag refreshes it;
  otherwise it lasts 7 days. Never cache output that belongs to one shell (`fnm env`).
- The full completion check runs once a day; other shells use `compinit -C`. Both leave
  out directories in `fpath` that other users can write to. `~/.zcompdump-insecure` lists
  them, if there are any.
- `zshrc` unsets `RPROMPT`, because `right_format` is empty in every Starship theme and
  asking for it would start a program at each prompt. Delete that line if you give the
  template a right prompt.

## Lessons Learned

### Vi Mode Recursion Fix

Both Starship and vi-mode define `zle-keymap-select` causing infinite recursion.

```zsh
# Fix in zshrc (see the "zle-keymap-select" comment block near Starship init)
if (( ${+widgets[zle-keymap-select]} )); then
    zle -D zle-keymap-select 2>/dev/null
fi
```

After Starship initializes, zshrc REPLACES its widget with a leaf function
(`_dotfiles-zle-keymap-select`) that sets the vi-mode cursor shape and calls
`zle reset-prompt` — the exact body of Starship's own widget, so the `❯`/`❮`
symbol swap keeps working. The rule that keeps this safe: **replace widgets,
never wrap them** — wrapper chains are what recursed ("maximum nested function
level reached").

### Vi Mode Backspace Fix

Zsh vi mode binds backspace to `vi-backward-delete-char`, which can't cross line boundaries
or backspace past the insert-mode entry point. Fixed by binding `backward-delete-char` in viins:

```zsh
# Fix in zshrc (see the "vi mode backspace" comment block)
bindkey -M viins '^?' backward-delete-char
bindkey -M viins '^H' backward-delete-char
```

This is the zsh equivalent of vim's `set backspace=indent,eol,start`.

### Why Not Oh-My-Zsh

- Adds 500ms+ to startup
- Bloated with unused features
- OMZ git plugin silently overrides curated aliases with wrong meanings
- Zinit is 10x faster with turbo mode

### Failed Approaches

- **Prezto** - Still 300ms+ startup
- **Antigen** - No parallel loading
- **Powerline** - Python-based, very slow
- **zcompile** - Negligible improvement

## Troubleshooting

**Slow startup**: Use `zinit wait` for plugins

**Completions broken**: Run `rm -rf ~/.zcompdump* && exec zsh`

**Completions of one directory missing**: `~/.zcompdump-insecure` names the directories that
zsh does not trust. If others can write to it, run `chmod go-w` on that directory, then the
command above. If it belongs to another user, such as the account that installed Homebrew,
that does not help: zsh loads only completions that belong to you or to root.

**Script runs another version than the prompt**: `zshenv` adds a directory to `PATH`
only when it is missing, so scripts inherit the order that `zshrc` set up. Compare
`print -l $path` with `zsh -c 'print -l $path'`; they must match. To run one script with the
tools of the system, use `PATH=/usr/bin:$PATH <script>`. A login shell that is not
interactive does not read `zshrc`. Its scripts get Homebrew and our other directories in
front of the system ones from `zshenv`, but no pyenv or fnm.

**Stale tool setup**: Run `rm ~/.cache/zsh/*.zsh && exec zsh`

**Debug**: `zsh -x -i -c exit 2>&1 | head -50`
