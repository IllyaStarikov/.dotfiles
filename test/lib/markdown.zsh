#!/usr/bin/env zsh
# Read the Markdown pages of the repository, for the tests that compare them with the code.
# test/unit/framework/markdown_test.zsh tests the functions.

# Print one section of a page, with its subsections and without its title.
# Usage: section <file> <title>
section() {
  awk -v wanted="$2" '
    /^```/ { fenced = !fenced }
    !fenced && /^#+ / {
      level = index($0, " ") - 1
      if (substr($0, level + 2) == wanted) { depth = level; next }
      if (level <= depth) { depth = 0 }
    }
    depth
  ' "$1"
}

# Print the lines of the fenced blocks in one language, from standard input.
# Usage: code_in <language>
code_in() {
  awk -v start='```'"$1" '/^```/ { inside = !inside; wanted = $0 == start; next } inside && wanted'
}

# Print the cells of each table row in standard input, without the titles and the line below them,
# with a tab between the cells and without backticks. A cell writes | as \|.
table_rows() {
  awk '
    !/^\|/ { row = 0; next }
    ++row > 2 {
      gsub(/\\\|/, "\001")
      gsub(/^\| *| *\|$|`/, "")
      gsub(/ *\| */, "\t")
      gsub("\001", "|")
      print
    }
  '
}

# Print the names of the commands in a line of shell code, one per line, also those in each $( ).
# Usage: commands_in <line>
commands_in() {
  setopt local_options extended_glob
  local word part
  local -a parts
  local -i first=1
  for word in ${(Z+C+)1}; do
    # The text before the first $( is not a command.
    parts=("${(@s:$(:)word}")
    for part in ${parts[2,-1]}; do
      commands_in "${part%\)*}"
    done
    if [[ "$word" == ('|'|'||'|'&&'|';') ]]; then
      first=1
    elif (( first )) && [[ "$word" != [[:alnum:]_]##=* ]]; then
      # A backslash is there to get around an alias.
      print -r -- "${word#\\}"
      first=0
    fi
  done
}
