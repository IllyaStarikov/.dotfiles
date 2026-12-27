# Modern CLI Tools

> **What replaces the traditional Unix commands here, and which names change**

## Replacements

| Traditional | Modern                                               | What it adds                                         |
| ----------- | ---------------------------------------------------- | ---------------------------------------------------- |
| `ls`        | **[eza](https://eza.rocks/)**                        | Git status, tree view, icons                         |
| `cat`       | **[bat](https://github.com/sharkdp/bat)**            | Syntax highlighting, line numbers, Git changes       |
| `find`      | **[fd](https://github.com/sharkdp/fd)**              | Short syntax, skips what `.gitignore` lists          |
| `grep`      | **[ripgrep](https://github.com/BurntSushi/ripgrep)** | Searches in parallel, skips what `.gitignore` lists  |
| `sed`       | **[sd](https://github.com/chmln/sd)**                | Find and replace without sed's escapes               |
| `diff`      | **[delta](https://github.com/dandavison/delta)**     | Syntax highlighting, side by side; shows Git's diffs |
| `top`       | **[htop](https://htop.dev/)**                        | Mouse, search, tree view                             |
| `ps`        | **[procs](https://github.com/dalance/procs)**        | Columns with colors, search by name, tree view       |
| `df`        | **[duf](https://github.com/muesli/duf)**             | A table per kind of disk                             |
| `du`        | **[dust](https://github.com/bootandy/dust)**         | A tree of the largest directories                    |
| `ping`      | **[gping](https://github.com/orf/gping)**            | A graph, of several hosts at once                    |
| `dig`       | **[doggo](https://github.com/mr-karan/doggo)**       | Colors, JSON output, DNS over HTTPS                  |
| `curl`      | **[xh](https://github.com/ducaale/xh)**              | HTTPie's syntax, formatted JSON                      |

## Names That Change

Where the tool is installed, the traditional name runs it:

| You type | It runs                         |
| -------- | ------------------------------- |
| `ls`     | `eza --group-directories-first` |
| `tree`   | `eza --tree`                    |
| `cat`    | `bat`                           |
| `diff`   | `colordiff`                     |
| `top`    | `htop`                          |
| `ps`     | `procs`                         |
| `ping`   | `gping`                         |

`df` and `du` run duf and dust, but the system's tool when the first argument is a flag, as in
`du -sh`. `find`, `grep`, `sed`, `dig` and `curl` stay the system tools, because the modern ones
take other arguments: type `fd`, `rg`, `sd`, `doggo` or `xh` for those.

`command` in front of a name skips the alias: `command cat file`. Scripts never see the aliases.
[Tools Comparison](tools-comparison.md#arguments-that-changed) lists common arguments that the
modern tools do not take.

[Shell Commands](shell.md#listing) has the other listing aliases, such as `l` and `lt`.

## Configuration

- **ripgrep** reads `~/.ripgreprc`, a link to [`src/ripgreprc`](../../../src/ripgreprc), and
  `ripgrepconfig` edits it. It searches hidden files too, ignores case unless the pattern has a
  capital, and skips `node_modules`, caches and build output.
- **bat** and **delta** take their syntax colors from `BAT_THEME`, which `theme` sets with every
  switch: `OneHalfDark` or `OneHalfLight` for TokyoNight. `bat --list-themes` shows the names that
  exist.
- **delta** is the pager of `git diff`, `git log` and `git show`, set up in
  [`src/git/gitconfig`](../../../src/git/gitconfig): side by side, with line numbers. `n` and `N`
  jump to the next and the previous file or hunk.
- **fzf** lists files with `fd`, hidden ones included.

## Examples

### Finding Files

```bash
# Traditional
find . -name "*.py" -type f

# Modern
fd -e py

# With a preview
fd -e py | fzf --preview 'bat --color=always {}'
```

### Searching Text

```bash
# Traditional
grep -r "TODO" . --include="*.js"

# Modern
rg "TODO" -t js

# With two lines around each match
rg "TODO" -C 2
```

### Replacing Text

```bash
# Traditional; macOS and Linux disagree about -i
sed -i '' 's/old/new/g' file.txt

# Modern: show the change, then write it
sd --preview old new file.txt
sd old new file.txt
```

### Viewing Files

```bash
bat file.py            # With colors and line numbers
bat -n file.py         # Without the frame and the file name
bat --diff file.py     # Only the lines that changed since the last commit
```

### System Information

```bash
duf --only local       # Disks of this computer
dust -d 2              # Largest directories, two levels deep
procs --tree           # Processes below their parents
```

## Installation

On macOS, [`install.sh`](../../../src/setup/install.sh) installs eza, bat, fd, ripgrep, delta, htop,
fzf and colordiff. The others are optional:

```bash
brew install sd duf dust procs gping doggo xh
```

---

<p align="center">
  <a href="README.md">← Back to Commands</a>
</p>
