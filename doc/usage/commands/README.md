# Command Reference

> **Aliases, functions and tools for the shell**

## Pages

- [Shell Commands](shell.md) - Navigation, files, system, themes, maintenance
- [Git Commands](git.md) - Common workflows with the Git aliases
- [Modern CLI Tools](modern-cli.md) - Which tools replace the traditional ones, and how they are
  set up
- [Tools Comparison](tools-comparison.md) - Where they behave differently from the traditional ones

## Most Used Commands

```bash
# Navigation
z project              # Go to a directory you use often
l                      # List the files with details
lt                     # Show them as a tree

# Git
gs                     # Status
gaa                    # Add everything
gcm "fix: bug"         # Commit
gp                     # Push
lg                     # Lazygit

# Search
fd -e py               # Find Python files
rg "TODO"              # Search in files
vi "$(fd -e py | fzf)" # Pick a file and open it

# Files
trash file             # Delete, with a way back
extract archive.zip    # Unpack

# System
top                    # Processes
df                     # Free space
theme                  # Pick a theme
update                 # Update packages, plugins and tools
```

## How the Git Aliases Are Named

- `g` is `git`, and the next letters are the command: `gs` status, `gd` diff, `gco` checkout
- `gc*` commits: `gc`, `gcm` with a message, `gca` to amend. `gcb` creates a branch
- `gb*` lists branches: `gb`, `gba` with the remote ones
- `gp` pushes and `gpl` pulls

## Adding Your Own

Put an alias or function for all machines into
[`src/zsh/aliases.zsh`](../../../src/zsh/aliases.zsh), and one for this machine only into
`~/.zshrc.local`, which is not in the repository. `~/.zshrc` is a link to a file of the repository.

```bash
alias serve9000="serve 9000"
reload                 # Load the change into this shell
```

---

<p align="center">
  <a href="../README.md">← Back to Usage</a>
</p>
