# LaTeX with VimTeX

> **Compile on save, jump between the source and the PDF, and edit LaTeX by its structure**

[VimTeX](https://github.com/lervag/vimtex) runs the compiler, opens the PDF and brings the keys on
this page. Its settings are in
[`src/neovim/plugins/vimtex.lua`](../../../src/neovim/plugins/vimtex.lua). Labels, citations and
commands in the completion menu come from the language server texlab.

You need MacTeX or TeX Live with `latexmk`, and Skim or zathura for the PDF. The setup scripts
install none of these.

## Writing a Document

1. `nvim paper.tex` starts a new file from a template: an article with the usual packages.
2. `<leader>llc` compiles it, and again after each save. The PDF opens after the first success.
3. `<leader>lv` shows the place of the cursor in the PDF.

When a build has errors or warnings, a list of them opens below. The cursor stays where it was, and
the list closes after you have moved three times. `<leader>le` brings it back.

## Keys

| In TeX files                | Action                                                         |
| --------------------------- | -------------------------------------------------------------- |
| `<leader>llc`, `<leader>ll` | Compile after each save, or stop doing so                      |
| `<leader>lk`, `<leader>lls` | Stop                                                           |
| `<leader>lS`                | Compile once                                                   |
| `<leader>lL{motion}`        | Compile only these lines, also with a selection                |
| `<leader>lv`, `<leader>llv` | View the PDF                                                   |
| `<leader>le`                | Show or hide the errors                                        |
| `<leader>lo`                | Output of the compiler                                         |
| `<leader>lg`                | Status of the compiler                                         |
| `<leader>lT`, `<leader>llt` | Toggle the table of contents (TOC)                             |
| `<leader>lc`, `<leader>llk` | Clean up the auxiliary files                                   |
| `<leader>lC`, `<leader>llK` | Clean up in full, with the PDF                                 |
| `<leader>ls`                | Compile this file instead of the main file, or go back to that |
| `<leader>li`, `<leader>lli` | Info about the document and its compiler                       |
| `<leader>la`                | Context menu for the citation or command under the cursor      |
| `<leader>lX`                | Reload the state, after a change of the main file              |
| `tse`                       | Toggle the environment: itemize or enumerate                   |
| `tss`                       | Toggle the star of the environment, such as `align*`           |
| `ts$`                       | Toggle math in the line and on lines of its own                |
| `K`                         | Documentation of the package                                   |

`<leader>ll` starts only after half a second, because longer keys begin with it. Type their last
letter within that time: after it, `c` would be the change command.

| Motion     | Goes to                              |
| ---------- | ------------------------------------ |
| `]]`, `[[` | Next or previous section             |
| `]m`, `[m` | Next or previous `\begin`            |
| `]M`, `[M` | Next or previous `\end`              |
| `]n`, `[n` | Next or previous math                |
| `]r`, `[r` | Next or previous frame of the slides |
| `]/`, `[/` | Next or previous comment             |

`%` jumps between `\begin` and `\end`, and between other pairs. In insert mode, `]]` closes the
environment or bracket that is open.

After `i` (inside) or `a` (around), `e` is an environment, `c` a command, `$` math, `d` a pair of
delimiters, `m` an item and `P` a section. In these examples the cursor is on `word`:

| You type         | Before                               | After                            |
| ---------------- | ------------------------------------ | -------------------------------- |
| `viw<leader>llb` | `word`                               | `\textbf{word}`                  |
| `viw<leader>lli` | `word`                               | `\textit{word}`                  |
| `viw<leader>ll$` | `word`                               | `$word$`                         |
| `csctextbf<CR>`  | `\emph{word}`                        | `\textbf{word}`                  |
| `dsc`            | `\emph{word}`                        | `word`                           |
| `csequote<CR>`   | `\begin{center} word \end{center}`   | `\begin{quote} word \end{quote}` |
| `dse`            | `\begin{center} word \end{center}`   | `word`                           |
| `ds$`            | `$word$`                             | `word`                           |
| `ci$x<Esc>`      | `$word$`                             | `$x$`                            |
| `dae`            | `a \begin{center} word \end{center}` | `a`                              |
| `tsf`            | `$\frac{word}{2}$`                   | `$word/2$`                       |
| `tsd`            | `$(word)$`                           | `$\left(word\right)$`            |
| `tsc`            | `\section{word}`                     | `\section*{word}`                |

`:help vimtex-default-mappings` has the rest. For the text itself there are [snippets](snippets.md):
`fig`, `eq`, `itemize` and more.

## Options

| Option         | Value  | Effect                                                               |
| -------------- | ------ | -------------------------------------------------------------------- |
| `wrap`         | `on`   | Long lines continue on the next screen line                          |
| `textwidth`    | `100`  | Not applied while you type                                           |
| `shiftwidth`   | `2`    | Indentation                                                          |
| `spell`        | `on`   | Spell checking                                                       |
| `conceallevel` | `2`    | Symbols in place of their commands, except on the line of the cursor |
| `foldmethod`   | `expr` | Folds for the preamble and the sections                              |
| `foldlevel`    | `99`   | They are open at first; `zM` closes them                             |

`<leader>ec` turns the symbols off, and on again.

## Documents with Several Files

VimTeX finds the main file by itself when that file includes the others, and compiles it from any of
them. If it takes the wrong one, name the main file in one of these ways:

- A line at the top of the other file:

  ```latex
  % !TEX root = ../main.tex
  ```

- An empty file `main.tex.latexmain` next to `main.tex`.

After either, `<leader>lX` reads the new state. A chapter with the class `subfiles` starts as a
document of its own; `<leader>ls` changes to the main file.

## Compiler

[`src/language/latexmkrc`](../../../src/language/latexmkrc), which the setup links to
`~/.latexmkrc`, selects LuaLaTeX and biber. A line at the top of the main file selects another
engine for that document, here pdfLaTeX:

```latex
% !TEX program = pdflatex
```

### Shell Escape

It is off, because with it a document can run any command as you. Packages such as minted need it.
Turn it on for one build in the shell:

```bash
latexmk -shell-escape paper.tex
```

In Neovim, `:VimtexCompile -shell-escape` does the same until you stop the compiler. For a project
that uses LuaLaTeX, put this into a file `.latexmkrc` next to the main file:

```perl
$lualatex = 'lualatex --interaction=nonstopmode --shell-escape --synctex=1 %O %S';
```

## PDF Viewer

On macOS it is Skim if that is installed, and Preview otherwise. On Linux it is the first of
zathura, Evince and the default application. Only Skim and zathura can jump to a place.

To get from the PDF back to the source, set this in Skim under Settings > Sync, with the preset
Custom. Then click the text with Shift and Command held down.

- Command: `/opt/homebrew/bin/nvim`
- Arguments: `--headless -c "VimtexInverseSearch %line '%file'"`

## When Something Is Wrong

- **Nothing compiles:** `:checkhealth vimtex` says whether it finds the compiler and the viewer.
- **It compiles, but the PDF is wrong or missing:** `<leader>lo` has everything that `latexmk` and
  the engine printed, and `<leader>le` the errors.
- **Reports about overfull and underfull `\hbox` are missing from the list:** They are filtered out,
  with a few other messages. The list of filters is in `vimtex.lua`.

---

<p align="center">
  <a href="../README.md">← Back to Guides</a>
</p>
