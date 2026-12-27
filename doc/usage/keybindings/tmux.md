# tmux Keybindings

> **Windows, panes and copying in tmux**

## Prefix Key

**Press `C-a` (Ctrl+a) before every key below, except in copy mode.** tmux's own default, `C-b`, is
off.

The last column names the tmux command behind a key. `C-a ?` lists all keys, and `man tmux`
describes the commands.

| Key       | Action                                | tmux command  |
| --------- | ------------------------------------- | ------------- |
| `C-a C-a` | Send `C-a` to the program in the pane | `send-prefix` |

In a shell inside tmux, that is how you go to the start of the line.

## Sessions

| Key     | Action                       | tmux command       |
| ------- | ---------------------------- | ------------------ |
| `C-a s` | Pick a session from a list   | `choose-tree -Zs`  |
| `C-a $` | Rename the session           | `rename-session`   |
| `C-a d` | Detach, and leave it running | `detach-client`    |
| `C-a D` | Pick a client to detach      | `choose-client`    |
| `C-a (` | Previous session             | `switch-client -p` |
| `C-a )` | Next session                 | `switch-client -n` |

[Shell Commands](../commands/shell.md) has the aliases that start, list and end sessions, such as
`tma` to attach again.

## Windows

| Key       | Action                                      | tmux command      |
| --------- | ------------------------------------------- | ----------------- |
| `C-a c`   | New window, in the directory of the pane    | `new-window`      |
| `C-a &`   | Close the window, after a question          | `kill-window`     |
| `C-a ,`   | Rename the window                           | `rename-window`   |
| `C-a n`   | Next window                                 | `next-window`     |
| `C-a p`   | Previous window                             | `previous-window` |
| `C-a 1-9` | Go to a window by its number                | `select-window`   |
| `C-a w`   | Pick a window from a list                   | `choose-tree -Zw` |
| `C-a f`   | Find a window by its name, title or content | `find-window`     |

Windows count from 1. No key goes to the last window that you used, because `C-a l` moves between
panes. `C-a :` and `last-window` does it.

## Panes

### Splitting

| Key      | Action                                            | tmux command      |
| -------- | ------------------------------------------------- | ----------------- |
| `C-a \|` | New pane on the right, in the same directory      | `split-window -h` |
| `C-a -`  | New pane below, in the same directory             | `split-window -v` |
| `C-a %`  | New pane on the right, in the session's directory | `split-window -h` |
| `C-a "`  | New pane below, in the session's directory        | `split-window`    |

The new pane is the active one: after `C-a |`, `C-a h` goes back to the left.

### Moving Between Panes

| Key     | Action                        | tmux command     |
| ------- | ----------------------------- | ---------------- |
| `C-a h` | Left                          | `select-pane -L` |
| `C-a j` | Down                          | `select-pane -D` |
| `C-a k` | Up                            | `select-pane -U` |
| `C-a l` | Right                         | `select-pane -R` |
| `C-a ;` | Last pane                     | `last-pane`      |
| `C-a o` | Next pane                     | `select-pane -t` |
| `C-a q` | Show the numbers of the panes | `display-panes`  |

tmux and Neovim do not share keys: `C-h`, `C-j`, `C-k` and `C-l` move between the windows of Neovim,
and stop at its edge.

### Resizing

| Key     | Action                 | tmux command       |
| ------- | ---------------------- | ------------------ |
| `C-a H` | Border 5 columns left  | `resize-pane -L 5` |
| `C-a J` | Border 5 lines down    | `resize-pane -D 5` |
| `C-a K` | Border 5 lines up      | `resize-pane -U 5` |
| `C-a L` | Border 5 columns right | `resize-pane -R 5` |

Within half a second, the letter alone repeats it.

### Arranging

| Key         | Action                               | tmux command     |
| ----------- | ------------------------------------ | ---------------- |
| `C-a x`     | Close the pane, after a question     | `kill-pane`      |
| `C-a z`     | Zoom the pane, or end the zoom       | `resize-pane -Z` |
| `C-a !`     | Move the pane to a window of its own | `break-pane`     |
| `C-a Space` | Next layout                          | `next-layout`    |
| `C-a {`     | Swap with the pane before            | `swap-pane -U`   |
| `C-a }`     | Swap with the pane after             | `swap-pane -D`   |

## Copy Mode

### Starting

| Key        | Action                     | tmux command   |
| ---------- | -------------------------- | -------------- |
| `C-a [`    | Copy mode                  | `copy-mode`    |
| `C-a PgUp` | Copy mode, and a page up   | `copy-mode -u` |
| `C-a ]`    | Paste what was copied last | `paste-buffer` |

### Moving

These keys need no prefix.

| Key   | Action                            | tmux command      |
| ----- | --------------------------------- | ----------------- |
| `h`   | Left                              | `cursor-left`     |
| `j`   | Down                              | `cursor-down`     |
| `k`   | Up                                | `cursor-up`       |
| `l`   | Right                             | `cursor-right`    |
| `w`   | Next word                         | `next-word`       |
| `b`   | Previous word                     | `previous-word`   |
| `f`   | To a character on the line        | `jump-forward`    |
| `F`   | The same, backward                | `jump-backward`   |
| `0`   | Start of the line                 | `start-of-line`   |
| `$`   | End of the line                   | `end-of-line`     |
| `g`   | Top of the history                | `history-top`     |
| `G`   | Bottom                            | `history-bottom`  |
| `C-u` | Half a page up                    | `halfpage-up`     |
| `C-d` | Half a page down                  | `halfpage-down`   |
| `C-b` | A page up                         | `page-up`         |
| `C-f` | A page down                       | `page-down`       |
| `/`   | Search down                       | `search-forward`  |
| `?`   | Search up                         | `search-backward` |
| `n`   | Next match                        | `search-again`    |
| `N`   | Next match in the other direction | `search-reverse`  |

### Selecting and Copying

| Key     | Action                                     | tmux command           |
| ------- | ------------------------------------------ | ---------------------- |
| `v`     | Start a selection                          | `begin-selection`      |
| `V`     | Select the line                            | `select-line`          |
| `C-v`   | Switch between lines and a block, with `v` | `rectangle-toggle`     |
| `y`     | Copy, and leave copy mode                  | `copy-pipe-and-cancel` |
| `Enter` | The same                                   | `copy-pipe-and-cancel` |
| `Esc`   | Leave copy mode                            | `cancel`               |
| `q`     | The same                                   | `cancel`               |

Copied text goes to the system clipboard, also over SSH when the terminal supports OSC 52.

## Other Keys

| Key     | Action                         | tmux command      |
| ------- | ------------------------------ | ----------------- |
| `C-a ?` | List all keys                  | `list-keys`       |
| `C-a :` | Type a tmux command            | `command-prompt`  |
| `C-a r` | Load `~/.tmux.conf` again      | `source-file`     |
| `C-a t` | Show a clock                   | `clock-mode`      |
| `C-a i` | Show information on the window | `display-message` |
| `C-a ~` | Show the messages of tmux      | `show-messages`   |

## Mouse

| Action                           | What it does          |
| -------------------------------- | --------------------- |
| Click a pane                     | Go to the pane        |
| Click a window in the status bar | Go to the window      |
| Drag the border of a pane        | Resize the pane       |
| Scroll up                        | Copy mode, and scroll |
| Drag over text                   | Copy it               |
| Double-click                     | Copy the word         |
| Triple-click                     | Copy the line         |
| Right-click                      | Open a menu           |

A program that handles the mouse itself, such as Neovim, gets the scrolling, the selection and the
clicks in its pane.

---

<p align="center">
  <a href="README.md">← Back to Keybindings</a>
</p>
