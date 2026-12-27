# Shell Commands Reference

> **The aliases, functions and scripts that a shell has**

They come from [`src/zsh/aliases.zsh`](../../../src/zsh/aliases.zsh),
[`src/zsh/zshrc`](../../../src/zsh/zshrc) and [`src/scripts`](../../../src/scripts/README.md).
`which <name>` prints what a name runs. Most aliases for a tool exist only where it is installed.

Git has [a page of its own](git.md).

## Navigation

| Command                      | Description                                                                      |
| ---------------------------- | -------------------------------------------------------------------------------- |
| `z name`                     | Go to the directory with `name` in its path that you use most, and most recently |
| `cd -`                       | Go back to the previous directory                                                |
| `..`, `...`, `....`, `.....` | Go up one, two, three or four levels                                             |
| `rcd`                        | Browse with ranger, and stay in the directory where you quit                     |

The name of a directory is enough: `src/zsh` does what `cd src/zsh` does.

| Command     | Directory     |
| ----------- | ------------- |
| `home`      | `~`           |
| `dotfiles`  | `~/.dotfiles` |
| `projects`  | `~/Projects`  |
| `desktop`   | `~/Desktop`   |
| `documents` | `~/Documents` |
| `downloads` | `~/Downloads` |

## Files

### Listing

These run eza. Without it, only `l`, `ls` and `tree` exist, and use the system tools.

| Command          | Description                                               |
| ---------------- | --------------------------------------------------------- |
| `ls`             | Names, directories first                                  |
| `lsi`            | The same with icons                                       |
| `l`              | Long list with hidden files, Git status, icons and titles |
| `lai`, `lli`     | Long list with icons: with or without hidden files        |
| `lh`             | Long list with hidden files, without icons                |
| `lS`             | The same, largest file first                              |
| `lt`             | Tree, two levels deep                                     |
| `lt_size`        | The same, largest file last                               |
| `l1`, `l2`, `l3` | Tree, one to three levels deep                            |
| `tree`           | The whole tree                                            |

### Finding and Viewing

| Command                                                        | Description                                                 |
| -------------------------------------------------------------- | ----------------------------------------------------------- |
| `fd name`                                                      | Find files and directories by name                          |
| `rg pattern`                                                   | Search in files                                             |
| `search pattern`                                               | The same, ignoring case, with three lines around each match |
| `todos`                                                        | Lines with TODO, FIX, FIXME, NOTE, HACK or XXX              |
| `fixmes`                                                       | Lines with FIX or FIXME                                     |
| `notes`                                                        | Lines with NOTE                                             |
| `pygrep pattern`                                               | Search in Python files                                      |
| `cssgrep`, `htmlgrep`, `jsgrep`, `luagrep`, `mdgrep`, `tsgrep` | The same for other languages                                |
| `cat file`                                                     | Show a file with colors (bat)                               |
| `c file`                                                       | The same without the marks for changes in Git               |
| `preview file`                                                 | The same as `c`, with colors in a pipe too                  |
| `diff a b`                                                     | Compare two files in color (colordiff)                      |
| `json file`                                                    | Print JSON indented; reads standard input without a file    |

`grep`, `find` and `sed` are the system tools.

### Changing

| Command                 | Description                                                                      |
| ----------------------- | -------------------------------------------------------------------------------- |
| `trash file`, `rn file` | Move to the Trash                                                                |
| `emptytrash`            | Delete what is in the Trash for good, with sudo, after you type `yes`            |
| `cleanup`               | Delete `.DS_Store` and `.pyc` files below this directory, after a question       |
| `extract file.zip`      | Unpack an archive: tar, zip, 7z, rar and more                                    |
| `fix-ssh`               | Give `~/.ssh` the permissions that ssh wants                                     |
| `copy`, `paste`         | Send standard input to the clipboard, or print it; `paste a b` still joins files |
| `copyfile file`         | Copy the content of a file                                                       |

## System

### Processes and Ports

| Command      | Description                                       |
| ------------ | ------------------------------------------------- |
| `ps`         | List processes (procs)                            |
| `psg name`   | Search the processes that the system's `ps` lists |
| `top`        | Watch processes (htop)                            |
| `cpu`, `mem` | Watch processes by CPU or memory use (macOS)      |
| `listening`  | Your processes that listen on a port              |
| `ports`      | TCP connections and open ports                    |

To stop what listens on port 3000: `lsof -ti :3000 | xargs kill`.

### Disk

| Command   | Description                                                                |
| --------- | -------------------------------------------------------------------------- |
| `df`      | Free space per disk (duf); with a flag, such as `df -h`, the system's `df` |
| `du`      | Space per directory (dust); with a flag, the system's `du`                 |
| `disk`    | Size of each directory here, largest first                                 |
| `biggest` | The 20 largest of them                                                     |

### Network

| Command        | Description                                                                                      |
| -------------- | ------------------------------------------------------------------------------------------------ |
| `myip`         | Public address; also `ip`, where the system has no `ip` tool                                     |
| `localip`      | Address in the local network                                                                     |
| `ips`          | All addresses of this computer                                                                   |
| `ping host`    | Ping with a graph (gping)                                                                        |
| `speedtest`    | Measure the connection; exists after `brew install speedtest-cli`                                |
| `wifi-debug`   | Read and test the current Wi-Fi (macOS)                                                          |
| `serve [port]` | Serve this directory over HTTP to this computer only, on port 8000                               |
| `share [port]` | Serve it to the whole network; refuses your home directory, and ones with `.ssh` or `.env` files |

## Development

| Command            | Description                                              |
| ------------------ | -------------------------------------------------------- |
| `vi file`          | Neovim; `vim` is Vim itself                              |
| `lg`               | Lazygit                                                  |
| `tm`, `tma`, `tmn` | tmux: start, attach, new session                         |
| `tml`, `tmk`       | tmux: list sessions, kill this session                   |
| `txs name`, `txl`  | Start a tmuxinator project, or list them                 |
| `py`               | `python3`, in the version that `pyenv` selects           |
| `pip`              | `pip3`                                                   |
| `fnm use 22`       | Change the Node.js version; `cd` does it for an `.nvmrc` |
| `scratchpad`       | Edit a temporary file                                    |
| `fixy file`        | Format a file, in whatever language it is                |
| `h`, `j`           | Recent commands, and jobs in the background              |

There are more for Docker (`d`, `dps`, `dex`), Kubernetes (`k`, `kgp`) and pandoc (`md2pdf`): see
`aliases.zsh`.

## Configuration

### Quick Edits

| Command           | Opens                     |
| ----------------- | ------------------------- |
| `zshconfig`       | `~/.zshrc`                |
| `vimconfig`       | `~/.config/nvim/init.lua` |
| `tmuxconfig`      | `~/.tmux.conf`            |
| `gitconfig`       | `~/.gitconfig`            |
| `sshconfig`       | `~/.ssh/config`           |
| `alacrittyconfig` | `src/alacritty.toml`      |
| `weztermconfig`   | `src/wezterm/wezterm.lua` |
| `ripgrepconfig`   | `src/ripgreprc`           |

After a change to the shell files, `reload` loads them into the open shell.

### Themes

| Command                  | Description                                                  |
| ------------------------ | ------------------------------------------------------------ |
| `theme`                  | Pick a theme from a list with a preview                      |
| `theme --auto`           | Follow the light or dark appearance of the system            |
| `theme dark`, `dark`     | The default dark theme                                       |
| `theme light`, `light`   | The default light theme                                      |
| `theme catppuccin mocha` | A theme by family and variant                                |
| `theme --list`           | List the themes                                              |
| `theme --local storm`    | Change only this terminal and tmux session, until they close |
| `theme-local storm`      | Change only the colors of bat, delta and fzf in this shell   |

Without a terminal or fzf, `theme` does what `theme --auto` does.

### Maintenance

| Command             | Description                                                                              |
| ------------------- | ---------------------------------------------------------------------------------------- |
| `update`            | Update the dotfiles, packages, plugins and tools                                         |
| `update --dry-run`  | Show what that would do                                                                  |
| `dotfiles-symlinks` | Link the files in your home directory to this repository again                           |
| `dotfiles-test`     | Run the tests of this repository                                                         |
| `nvim-health`       | Neovim's health check                                                                    |
| `nvim-clean`        | Delete Neovim's cache and plugins, which it downloads again; notes and undo history stay |
| `envs`, `envsc`     | Print the environment without secrets, or also copy it                                   |
| `path`              | Print the entries of `PATH`, one per line                                                |

## Environment Variables

| Variable               | Description                                                    |
| ---------------------- | -------------------------------------------------------------- |
| `$EDITOR`, `$VISUAL`   | `nvim`, or else `vim` or `vi`                                  |
| `$DOTFILES`            | This repository                                                |
| `$MACOS_THEME`         | Name of the current theme, such as `tokyonight_storm`          |
| `$BAT_THEME`           | Matching syntax theme for bat and delta                        |
| `$LESS`                | Options for less: colors, no wrapping, case-insensitive search |
| `$RIPGREP_CONFIG_PATH` | `~/.ripgreprc`                                                 |
| `$FZF_DEFAULT_OPTS`    | Layout and colors of fzf                                       |

Settings for one machine go into `~/.zshrc.local`, and secrets into `~/.env.zsh`. Neither is in
this repository.

---

<p align="center">
  <a href="../README.md">← Back to Usage</a>
</p>
