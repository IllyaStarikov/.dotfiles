# Demo Assets

Files for the demo session that the screenshots in the top-level README show.

## Files

| File                  | Purpose                                                       |
| --------------------- | ------------------------------------------------------------- |
| `demo.tex`            | Document for the VimTeX tab                                   |
| `demo.pdf`            | The compiled `demo.tex`                                       |
| `sample.py`           | Badly formatted Python for `fixy`, with smart quotes          |
| `demo_project.tar.gz` | Small project for `extract`                                   |
| `ai-evolution`        | Animated history of AI assistants; not part of the session    |

## Usage

The `dot_demo` session is a tmuxinator template in the private repository:

```bash
tmuxinator start dot_demo
```

Do not format `sample.py`: the demo shows what `fixy` would change.

## Regenerating

```bash
cd ~/.dotfiles/doc/assets

# PDF, with the TeX engine that ~/.latexmkrc selects
latexmk demo.tex

# Archive. Without the variable, tar on macOS adds a "._" file for every file.
extract demo_project.tar.gz # then edit the files in demo_project
COPYFILE_DISABLE=1 tar -czf demo_project.tar.gz demo_project
```
