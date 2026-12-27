# Keybindings Reference

> **The keys of Neovim, tmux and the shell**

## Quick Navigation

- **[Neovim](neovim.md)** - Editor keybindings
- **[tmux](tmux.md)** - Terminal multiplexer
- **[Shell](shell.md)** - Zsh vi-mode, fzf and shortcuts

## Universal Principles

### Vi-Style Navigation

Everywhere possible, we use vi-style keys:

| Key | Movement | Used In             |
| --- | -------- | ------------------- |
| `h` | Left     | Neovim, tmux, shell |
| `j` | Down     | Neovim, tmux, shell |
| `k` | Up       | Neovim, tmux, shell |
| `l` | Right    | Neovim, tmux, shell |

### Leader Keys

| Tool   | Leader   | Usage                |
| ------ | -------- | -------------------- |
| Neovim | `Space`  | Most custom commands |
| tmux   | `Ctrl-a` | All tmux commands    |

### Consistency Patterns

1. **Window Management**
   - `<leader>w` prefix in Neovim, and `Ctrl-h/j/k/l` to move between its windows
   - `Ctrl-a` prefix in tmux, and `Ctrl-a h/j/k/l` to move between its panes

2. **Search Operations**
   - `/` searches forward and `?` backward in Neovim and in tmux's copy mode
   - In the shell's normal mode, `/` searches older commands and `?` newer ones
   - `n` for the next match, and `N` for the next one in the other direction

3. **Copy/Paste**
   - In Neovim and tmux, select with `v` and copy with `y`
   - Both copy to the system clipboard; the shell's normal mode has a buffer of its own

## Quick Reference Card

### Essential Navigation

```
TOOL      COMMAND            ACTION
────────────────────────────────────────
Neovim    <leader>ff         Find files
          <leader>fg         Grep text
          <leader>fb         Browse buffers
          gd                 Go to definition

tmux      Ctrl-a c           New window
          Ctrl-a n/p         Next/prev window
          Ctrl-a |           Vertical split
          Ctrl-a -           Horizontal split

Shell     Ctrl-r             Search history
          Ctrl-t             Insert file path
          Alt-c              Jump directory
          ESC                Vi mode
```

### Productivity Shortcuts

```
CONTEXT   KEYS               ACTION
────────────────────────────────────────
AI        <leader>ac         AI chat
          <leader>aa         AI actions palette
          <leader>ae         Explain code (visual)

Code      <leader>ca         Code action
          <leader>rn         Rename symbol
          <leader>cr         Run file

Windows   Ctrl-h/j/k/l       Go to another window
          <leader>bd         Delete buffer
          <leader>w-         Split horizontal
          <leader>w|         Split vertical

Open      <leader>oe         File explorer
          <leader>ot         Terminal
          <leader>gg         LazyGit
```

## Learning Path

1. **Week 1**: Master basic navigation (`hjkl` everywhere)
2. **Week 2**: Learn leader key commands
3. **Week 3**: Add visual mode operations
4. **Week 4**: Advanced combinations and macros

---

<p align="center">
  <a href="../README.md">← Back to Usage</a>
</p>
