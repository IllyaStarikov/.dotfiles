# Shell Keybindings

> **Zsh with vi keys, fzf, and a few keys of its own**

`C-` is Ctrl and `M-` is Option, or Alt on a PC keyboard. The last column names the zsh widget
behind a key. `man zshzle` describes each widget, and `bindkey -M viins` and `bindkey -M vicmd` list
all keys of insert mode and normal mode.

## Vi Mode

A new prompt starts in insert mode.

- **Insert mode**: beam cursor, `❯` prompt symbol
- **Normal mode**: block cursor, yellow `❮` prompt symbol

## Normal Mode

### To Insert Mode

| Key | Action                          | Widget          |
| --- | ------------------------------- | --------------- |
| `i` | Insert before the cursor        | `vi-insert`     |
| `a` | Insert after the cursor         | `vi-add-next`   |
| `I` | Insert at the start of the line | `vi-insert-bol` |
| `A` | Insert at the end of the line   | `vi-add-eol`    |

### Movement

| Key | Action                       | Widget                          |
| --- | ---------------------------- | ------------------------------- |
| `h` | Left                         | `vi-backward-char`              |
| `l` | Right                        | `vi-forward-char`               |
| `w` | Next word                    | `vi-forward-word`               |
| `b` | Previous word                | `vi-backward-word`              |
| `e` | End of the word              | `vi-forward-word-end`           |
| `0` | Start of the line            | `vi-digit-or-beginning-of-line` |
| `^` | First character that is text | `vi-first-non-blank`            |
| `$` | End of the line              | `vi-end-of-line`                |

### Editing

| Key | Action                                                | Widget                    |
| --- | ----------------------------------------------------- | ------------------------- |
| `x` | Delete the character under the cursor                 | `vi-delete-char`          |
| `X` | Delete the character before the cursor                | `vi-backward-delete-char` |
| `D` | Delete to the end of the line                         | `vi-kill-eol`             |
| `C` | Change to the end of the line                         | `vi-change-eol`           |
| `d` | Delete: `dw` a word, `db` a word back, `dd` the line  | `vi-delete`               |
| `c` | Change: `cw` a word, `cia` an argument, `cc` the line | `vi-change`               |
| `y` | Copy: `yw` a word, `yy` the line                      | `vi-yank`                 |
| `p` | Paste after the cursor                                | `vi-put-after`            |
| `P` | Paste before the cursor                               | `vi-put-before`           |
| `.` | Repeat the last change                                | `vi-repeat-change`        |
| `u` | Undo                                                  | `undo`                    |
| `v` | Edit the command in `$EDITOR`                         | `edit-command-line`       |

Copying and pasting here uses a buffer of zsh, not the system clipboard. To redo, type `:redo` and
Enter: `C-r` searches the history, with fzf.

### Text Objects

After `d`, `c` or `y`:

| Key  | Action                             | Widget                 |
| ---- | ---------------------------------- | ---------------------- |
| `iw` | The word                           | `select-in-word`       |
| `aw` | The word and the blanks next to it | `select-a-word`        |
| `iW` | The text up to the next blanks     | `select-in-blank-word` |
| `aW` | The same, and the blanks           | `select-a-blank-word`  |
| `ia` | The argument, without its quotes   | `select-in-shell-word` |
| `aa` | The argument, with its quotes      | `select-a-shell-word`  |

There are no objects for quotes and brackets. Where Neovim has `ci"`, use `cia`.

### History and Marks

| Key     | Action                             | Widget                       |
| ------- | ---------------------------------- | ---------------------------- |
| `k`     | Previous command                   | `up-line-or-history`         |
| `j`     | Next command                       | `down-line-or-history`       |
| `/`     | Search older commands              | `vi-history-search-backward` |
| `?`     | Search newer commands              | `vi-history-search-forward`  |
| `n`     | Next match                         | `vi-repeat-search`           |
| `N`     | Next match in the other direction  | `vi-rev-repeat-search`       |
| `m`     | Set a mark in the line: `ma`       | `vi-set-mark`                |
| `` ` `` | Go to a mark: a backtick, then `a` | `vi-goto-mark`               |

## Insert Mode

### Editing

| Key           | Action                                           | Widget                 |
| ------------- | ------------------------------------------------ | ---------------------- |
| `Esc`         | Go to normal mode                                | `vi-cmd-mode`          |
| `C-a`         | Go to the start of the line                      | `beginning-of-line`    |
| `C-e`         | Go to the end of the line                        | `end-of-line`          |
| `M-b`         | Go back a word                                   | `backward-word`        |
| `M-f`         | Go forward a word                                | `forward-word`         |
| `Backspace`   | Delete the character before the cursor           | `backward-delete-char` |
| `C-w`         | Delete the word before the cursor                | `backward-kill-word`   |
| `M-Backspace` | The same                                         | `backward-kill-word`   |
| `M-d`         | Delete the word after the cursor                 | `kill-word`            |
| `C-k`         | Delete to the end of the line                    | `kill-line`            |
| `C-u`         | Delete back to where you entered insert mode     | `vi-kill-line`         |
| `M-.`         | Insert the last argument of the previous command | `insert-last-word`     |
| `C-x r`       | Reset the line editor when it is stuck           | `reset-completion`     |

On a new prompt, `C-u` clears the line. After a visit to normal mode it stops where you came back:
`Esc` `dd` clears the line then.

### Completion

| Key   | Action           | Widget           |
| ----- | ---------------- | ---------------- |
| `Tab` | Complete         | `fzf-completion` |
| `C-d` | List the choices | `list-choices`   |

When there are several choices, press `Tab` again to go through them, or use the arrow keys. After
`**`, `Tab` opens fzf: `nvim **` and `Tab` picks files.

### History

| Key   | Action                               | Widget                               |
| ----- | ------------------------------------ | ------------------------------------ |
| `C-p` | Previous command                     | `up-line-or-history`                 |
| `C-n` | Next command                         | `down-line-or-history`               |
| `C-s` | Search newer commands while you type | `history-incremental-search-forward` |

## Either Mode

### fzf

| Key   | Action                        | Widget               |
| ----- | ----------------------------- | -------------------- |
| `C-r` | Pick a command of the history | `fzf-history-widget` |
| `C-t` | Insert the path of a file     | `fzf-file-widget`    |
| `M-c` | Change to a directory         | `fzf-cd-widget`      |

Without fzf, `C-r` is the plain history search of zsh in insert mode, and redoes in normal mode.

### Navigation

| Key       | Action                             | Widget                 |
| --------- | ---------------------------------- | ---------------------- |
| `Up`      | Previous command, or line above    | `up-line-or-history`   |
| `Down`    | Next command, or line below        | `down-line-or-history` |
| `Left`    | Left                               | `vi-backward-char`     |
| `Right`   | Right                              | `vi-forward-char`      |
| `M-Left`  | Back a word                        | `backward-word`        |
| `M-Right` | Forward a word                     | `forward-word`         |
| `C-Left`  | Back a word                        | `backward-word`        |
| `C-Right` | Forward a word                     | `forward-word`         |
| `Home`    | Start of the line                  | `beginning-of-line`    |
| `End`     | End of the line                    | `end-of-line`          |
| `Delete`  | Delete the character at the cursor | `delete-char`          |

### Long Commands

| Key       | Action                                              | Widget              |
| --------- | --------------------------------------------------- | ------------------- |
| `C-x C-e` | Edit the command in `$EDITOR`                       | `edit-command-line` |
| `C-q`     | Put the line aside, and get it back after a command | `push-line-or-edit` |
| `C-l`     | Clear the screen                                    | `clear-screen`      |

`C-q` also rescues a command of several lines. At a `∙` continuation prompt it pulls the whole
half-typed construct (`for`, `while`, `if`) back into one buffer that you can edit.

## Plugins

### zsh-autosuggestions

| Key     | Action                                 | Widget            |
| ------- | -------------------------------------- | ----------------- |
| `Right` | Accept the suggestion                  | `vi-forward-char` |
| `C-e`   | Accept the suggestion                  | `end-of-line`     |
| `M-f`   | Accept the next word of the suggestion | `forward-word`    |

### fast-syntax-highlighting

It has no keys. The colors show what zsh will make of the line:

- **Green**: a command, alias or function that exists
- **Red**: a command that does not
- **Yellow**: text in quotes
- **Cyan**: options
- **Magenta**: paths that exist

### z (Directory Jumper)

| Command        | Action                                             |
| -------------- | -------------------------------------------------- |
| `z pattern`    | Go to the best match among the directories you use |
| `z -l pattern` | List the matches                                   |
| `z -e pattern` | Print the best match                               |
| `z -c pattern` | Match only below the current directory             |

[Shell Commands](../commands/shell.md) has the aliases and functions.

## Terminal Control

While a program runs, the terminal handles these keys:

| Key   | Action                                                                   |
| ----- | ------------------------------------------------------------------------ |
| `C-c` | Interrupt the program. At a prompt: drop the line                        |
| `C-\` | Quit the program (SIGQUIT)                                               |
| `C-z` | Suspend the program: `fg` brings it back, `bg` runs it in the background |
| `C-d` | End the input. At an empty prompt: close the shell                       |

`C-s` and `C-q` do not pause the output here. `setopt NO_FLOW_CONTROL` gives both keys to the line
editor.

---

<p align="center">
  <a href="README.md">← Back to Keybindings</a>
</p>
