# Git Configuration

Modern Git setup with SSH signing, delta diffs, and security-first defaults.

## Files

- `gitconfig` - Main configuration
- `gitignore` - Global ignore patterns: machine noise and secrets, never project files
- `gitmessage` - Commit template: a free first line for the subject, then hints as comments
- `install-git-hooks` - Links the hook into this repo and the private repo inside it
- `pre-commit-hook` - Gitleaks secret scan (needs gitleaks 8.19 or newer)
- `setup-git-signing` - SSH signing setup for one machine

## Quick Setup

```bash
./src/git/install-git-hooks        # Install hooks
./src/git/setup-git-signing        # Configure SSH signing
```

`install-git-hooks -d <repo>` installs into another repository instead. A hook that is already
there and is not a symlink is kept as `pre-commit.backup`.

## Machine-Local Settings

`~/.gitconfig` is a symlink to the tracked `gitconfig`. Its last section includes
`~/.gitconfig.local`, which overrides anything above it and is never tracked:

```bash
git config --file ~/.gitconfig.local user.email me@work.example
git config --file ~/.gitconfig.local commit.gpgsign false  # a machine without an SSH key
```

`git config --global` follows the symlink and writes to the tracked file. That includes other
tools that call it, such as `gh auth setup-git` and `git lfs install`: check `git diff` after
running one, and move what it added to `~/.gitconfig.local`.

## Key Features

### Minimal Aliases (14 git-native)

Defined in `gitconfig` under `[alias]` (used as `git <alias>`):

```bash
git s     # status -sb
git l     # log --oneline --graph --decorate -20
git undo  # reset --soft HEAD~1
git amend # commit --amend --no-edit
git wip   # add -A && git commit -m 'WIP'
```

Shell shortcuts (`gs`, `ga`, `gc`, `gp`, `gl`, `gpl`, ...) are separate zsh
aliases in `src/zsh/aliases.zsh`.

### SSH Signing (Recommended)

```ini
[gpg]
    format = ssh
[user]
    signingkey = ~/.ssh/id_rsa.pub
[gpg "ssh"]
    allowedSignersFile = ~/.ssh/allowed_signers
```

`setup-git-signing` lists the public keys in `~/.ssh`, writes the chosen one to
`~/.gitconfig.local`, and adds it to `~/.ssh/allowed_signers`, which `git log --show-signature`
needs to verify a commit. Entries that are already in that file stay. `--key <file>` selects a key
without a question. git signs with `ssh-keygen`, or the program in `gpg.ssh.program`: without it
the script changes nothing and says what to install.

10x easier than GPG - no key expiration, already have SSH keys.

### Delta Integration

Beautiful side-by-side diffs with syntax highlighting:

```ini
[core]
    pager = exec \"$(command -v delta || command -v less || echo cat)\"
[interactive]
    diffFilter = command -v delta >/dev/null 2>&1 && exec delta --color-only || exec cat
[delta]
    side-by-side = true
    line-numbers = true
```

`git add -p` gets the colours only: it needs every line of the hunk to stay where it is.

### Security Settings

```ini
[transfer]
    fsckobjects = true  # Validate all objects, on fetch and on receive
[commit]
    gpgsign = true      # Sign all commits
```

## Lessons Learned

**Don't use GPG unless required** - SSH signing simpler, GitHub native.

**Keep aliases minimal** - Had 50+, nobody remembered them.

**Don't hardcode paths** - The installer links the hook of the checkout it is in, and the hook
reads the `.gitleaks.toml` of the repo it runs in, or the gitleaks defaults.

**Leave packing to git** - It already uses every core, and `pack.packSizeLimit` only splits local
packs, which slows lookups. It has no effect on a push.

**Use zdiff3 for merges** - Shows common ancestor, clearer than diff3.

## Common Issues

**Gitleaks blocking commits**: False positive? Add a `gitleaks:allow` comment to the line. This
repo's `.gitleaks.toml` exempts no path or pattern on purpose, and its `.gitleaksignore` is only for
findings in old commits.

**"gitleaks is not installed"**: Without gitleaks every commit is refused. On macOS run
`brew install gitleaks`. On Linux run `src/setup/install.sh`, or take 8.19 or newer from the
[releases](https://github.com/gitleaks/gitleaks/releases): Debian and Ubuntu package one that is too
old.

**Diffs are plain**: Without delta, git falls back to `less`, or to no pager when that is missing
too, and `git add -p` to plain hunks. Install it: `brew install git-delta`.

**Commits fail with "Couldn't load public key"**: Run `./setup-git-signing`. Without a key on the
machine, it prints the command that turns signing off there.

**Commits fail with "cannot run ssh-keygen"**: Install OpenSSH. Arch, for one, installs git without
it.

See [GitHub SSH Signing Docs](https://docs.github.com/en/authentication/managing-commit-signature-verification/telling-git-about-your-signing-key) for more details.
