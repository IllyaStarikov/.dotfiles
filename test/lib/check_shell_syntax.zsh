#!/usr/bin/env zsh
# Check the syntax of every shell script in the repository, for lint.yml and `make lint`.
#
# Usage: check_shell_syntax.zsh [repository]   (default: the one around this file)
#
# Takes the files that git tracks or could add, and reads each with the shell that runs it. A
# script is recognized by its #! line. *.zsh, *.sh and the files in src/zsh need none: zsh sources
# or autoloads those. Prints the errors with file and line. Exits with 1 if there was one, or if
# there was nothing to check.

cd -- "${1:-${0:A:h:h:h}}" || exit

typeset -a files
typeset -i checked=0 failed=0
typeset file first shell

files=("${(@0)$(git ls-files -z --cached --others --exclude-standard)}")
for file in "${files[@]}"; do
  # Not a file: a submodule, or one that was deleted but not yet committed
  [[ -f "$file" ]] || continue
  case "$file" in
    *.conf | *.md | *.json | *.toml) continue ;; # tmux.conf has a #! line for the editor.
  esac

  first=""
  IFS= read -r first <"$file"
  case "$first" in
    '#!'*zsh*) shell=zsh ;;
    '#!'*bash*) shell=bash ;;
    '#!'*[/\ ]sh(|\ *)) shell=sh ;;
    '#!'*) continue ;;
    *)
      [[ "$file" == (*.zsh|*.sh|src/zsh/*) ]] || continue
      shell=zsh
      ;;
  esac

  "$shell" -n "$file" || ((failed++))
  ((checked++))
done

if ((checked == 0)); then
  echo "No shell script found in $PWD" >&2
  exit 1
fi
echo "Checked $checked shell scripts, $failed with a syntax error"
((failed == 0))
