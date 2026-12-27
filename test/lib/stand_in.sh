#!/bin/bash
# Stands in for any program that a test replaces: `stand_in` in test_helpers.zsh makes links to
# a copy of this file. It runs the shell file "<name>.sh" next to the link that it was started
# through.
#
# macOS checks every new executable file when it is started for the first time, which takes a
# second or more on a busy machine. A link to an old one is not a new one, and the shell file is
# only read.

# The code under test may have made a link to that link.
__stand_in=$0
while [[ ! -e $__stand_in.sh && -L $__stand_in ]]; do
  __link=$(/usr/bin/readlink "$__stand_in")
  [[ $__link == /* ]] || __link=${__stand_in%/*}/$__link
  __stand_in=$__link
done

# shellcheck source=/dev/null
. "$__stand_in.sh"
