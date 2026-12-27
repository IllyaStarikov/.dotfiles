# Zinit Plugin Manager

> **Loads the four zsh plugins of this setup, three of them after the prompt has appeared**

`src/zsh/zshrc` loads its plugins with [Zinit](https://github.com/zdharma-continuum/zinit). The
first interactive shell installs both. The prompt itself is [Starship](https://starship.rs), and not
a plugin.

## Plugins

| Plugin                                       | What it does                  | Loaded           |
| -------------------------------------------- | ----------------------------- | ---------------- |
| `zsh-users/zsh-completions`                  | Completes more commands       | At the start     |
| `zdharma-continuum/fast-syntax-highlighting` | Colors a command as you type  | After the prompt |
| `zsh-users/zsh-autosuggestions`              | Suggests commands as you type | After the prompt |
| `agkozak/zsh-z`                              | `z name` goes to a directory  | After the prompt |

The suggestions come from the history, and `z` knows the directories that you have been to.

```bash
zinit ice blockf
zinit light zsh-users/zsh-completions

# zshrc runs compinit here

zinit wait lucid for \
    zdharma-continuum/fast-syntax-highlighting

ZSH_AUTOSUGGEST_MANUAL_REBIND=1
zinit wait lucid atload"!_zsh_autosuggest_start" for \
    zsh-users/zsh-autosuggestions

zinit ice wait"0" lucid
zinit light agkozak/zsh-z
```

`compinit` has to find what `zsh-completions` brings, so that plugin cannot wait. `zshrc` calls
`compinit` itself: no plugin here needs Zinit's `zicompinit`.

## Turbo Mode

A plugin with `wait` loads after the first prompt and does not delay it. `lucid` hides the message
that it has loaded.

To find out what makes a shell slow, run `time zsh -ic exit` and `zinit times`. The first one ends
before the plugins with `wait` load. The second one lists how long each plugin took.

## Adding a Plugin

A plugin for one machine goes into `~/.zshrc.local`, and one for all machines into `zshrc`, next to
the others:

```bash
# After the prompt
zinit wait lucid for zsh-users/zsh-history-substring-search

# The same, but only where npm is installed
zinit wait lucid has"npm" for lukechilds/zsh-better-npm-completion

# From a directory, which has the file my-plugin.plugin.zsh
zinit light ~/src/my-plugin
```

The words before `for` are ices. More of them:

| Ice               | Meaning                                                                  |
| ----------------- | ------------------------------------------------------------------------ |
| `wait"2"`         | Load the plugin about two seconds after the prompt                       |
| `has"tool"`       | Load it only when the command exists                                     |
| `if"[[ code ]]"`  | Load it only when this is true                                           |
| `atinit"command"` | Run a command before the plugin loads                                    |
| `atload"command"` | Run a command after it has loaded                                        |
| `blockf`          | Do not let it change `fpath`. Zinit installs its completions in any case |

A shell checks `has` and `if` once, when it would load the plugin, and not again when you go to
another directory.

To remove a plugin, delete its lines, and then its files:

```bash
zinit delete zsh-users/zsh-history-substring-search  # Asks first
```

## Commands

| Command                                      | What it does                                  |
| -------------------------------------------- | --------------------------------------------- |
| `zinit zstatus`                              | Show its directories, and count the plugins   |
| `zinit plugins`                              | List the loaded plugins                       |
| `zinit times`                                | List how long each plugin took to load        |
| `zinit status agkozak/zsh-z`                 | Show the Git status of a plugin               |
| `zinit self-update`                          | Update Zinit                                  |
| `zinit update`                               | Update all plugins                            |
| `zinit creinstall zsh-users/zsh-completions` | Install a plugin's completions, also new ones |
| `zinit completions`                          | List the installed completions, by plugin     |
| `zinit cdisable jest`                        | Turn off the completion for a command         |
| `zinit cenable jest`                         | Turn it on again                              |
| `zinit cclear`                               | Delete links to completions that are gone     |

The `update` command of this setup updates Zinit and the plugins as well. No update installs the
completions that are new in a plugin. Run `creinstall` for that.

## Troubleshooting

| Problem                             | What to do                                   |
| ----------------------------------- | -------------------------------------------- |
| Tab does not know a command         | `rm -f ~/.zcompdump*; exec zsh`              |
| It still does not after an update   | `zinit creinstall zsh-users/zsh-completions` |
| `compinit` says that a file is gone | `zinit cclear`                               |

To install Zinit and the plugins again:

```bash
rm -rf ~/.local/share/zinit ~/.zcompdump*
exec zsh
```

---

<p align="center">
  <a href="README.md">← Back to Terminal Guides</a>
</p>
