#!/usr/bin/env zsh
# Behavioral tests for extract: build real archives, unpack them, and look at
# the files and the exit status.

source "${0:A:h:h:h}/lib/test_helpers.zsh"

EXTRACT="$DOTFILES_DIR/src/scripts/extract"
WORK="$(mktemp -d "$TEST_TMP_DIR/extract.XXXXXX")"
CONTENT="some text to pack"
# The same text and a newline, packed by compress, which most Linux systems do not have
COMPRESSED=$'\037\235\220\163\336\264\051\003\202\116\031\074\164\012\276\001'
COMPRESSED+=$'\001\047\314\230\065\012\000'

# A private HOME also keeps the user's ~/.zshenv from changing PATH.
export HOME="$WORK/home"
export ZDOTDIR="$HOME"
mkdir -p "$HOME"

# Usage: extract_in <directory> [argument]...
# Sets OUT, ERR and RC.
extract_in() {
  local dir="$1"
  shift
  (cd "$dir" && "$EXTRACT" "$@" >"$WORK/out" 2>"$WORK/err" </dev/null)
  RC=$?
  OUT="$(<$WORK/out)"
  ERR="$(<$WORK/err)"
}

# Create an empty directory and print its path.
fresh_dir() {
  mktemp -d "$WORK/case.XXXXXX"
}

# Pack note.txt (in the current directory) into the file $1 as format $2.
pack() {
  local archive="$1" format="$2"
  case "$format" in
    tar) tar cf "$archive" note.txt ;;
    tar.*) tar cf - note.txt | "${format#tar.}" -c >"$archive" ;;
    zip) zip -q packed.zip note.txt && mv packed.zip "$archive" ;;
    7z) "$SEVEN_ZIP" a -t7z packed.7z note.txt >/dev/null && mv packed.7z "$archive" ;;
    compress) print -rn -- "$COMPRESSED" >"$archive" ;;
    *) "$format" -c <note.txt >"$archive" ;;
  esac
}

# Pack a file, remove it, extract it and compare it with the original.
# Usage: round_trip <archive name> <format> [unpacked name]
round_trip() {
  local archive="$1" format="$2" unpacked="${3:-note.txt}" dir
  local tool="${format#tar.}"
  [[ "$tool" == 7z ]] && tool="$SEVEN_ZIP"
  [[ "$tool" == compress ]] && tool=gzip

  test_case "extract $archive"
  if ! command -v "$tool" >/dev/null; then
    skip "$format archives cannot be made here: ${tool:-7z} is not installed"
    return
  fi

  dir="$(fresh_dir)"
  print -r -- "$CONTENT" >"$dir/note.txt"
  (cd "$dir" && pack "$archive" "$format") || { fail "Could not make $archive"; return; }
  rm "$dir/note.txt"

  extract_in "$dir" "$archive"
  assert_equals "$RC" 0 "extract $archive should succeed: $OUT $ERR" || return
  assert_contains "$OUT" "✓ Extracted: $archive" || return
  assert_equals "$(cat "$dir/$unpacked" 2>&1)" "$CONTENT" "$unpacked should be back" || return
  pass
}

describe "extract script behavioral tests"

SEVEN_ZIP="$(whence -p 7z || whence -p 7zz)"

round_trip a.tar tar
round_trip a.tar.gz tar.gzip
round_trip a.tgz tar.gzip
round_trip a.tar.bz2 tar.bzip2
round_trip a.tbz2 tar.bzip2
round_trip a.tar.xz tar.xz
round_trip a.txz tar.xz
round_trip a.tar.zst tar.zstd
round_trip a.tzst tar.zstd
round_trip A.TAR.GZ tar.gzip
round_trip a.zip zip
round_trip A.ZIP zip
round_trip a.7z 7z
round_trip note.txt.gz gzip
round_trip note.txt.bz2 bzip2
round_trip note.txt.xz xz
round_trip note.txt.zst zstd
round_trip note.txt.Z compress
round_trip NOTE.TXT.GZ gzip NOTE.TXT
round_trip NOTE.TXT.BZ2 bzip2 NOTE.TXT
round_trip NOTE.TXT.XZ xz NOTE.TXT
round_trip NOTE.TXT.ZST zstd NOTE.TXT
round_trip NOTE.TXT.z compress NOTE.TXT

test_damaged_archives_are_failures() {
  local dir name tool
  for name tool in bad.tar tar bad.tar.gz tar bad.tgz tar bad.tar.bz2 tar bad.tar.xz tar \
    bad.zip unzip bad.gz gzip bad.bz2 bzip2 bad.xz xz bad.Z gzip BAD.GZ gzip; do
    if ! command -v "$tool" >/dev/null; then
      skip "$name: $tool is not installed"
      continue
    fi
    dir="$(fresh_dir)"
    print "this is not an archive" >"$dir/$name"
    extract_in "$dir" "$name"
    assert_failure "$RC" "$name is damaged"
    assert_not_contains "$OUT$ERR" "✓ Extracted" "$name is damaged"
    assert_contains "$ERR" "Error: could not extract '$name'"
    assert_file_exists "$dir/$name" "A failure should keep the archive"
  done
}

test_failed_decompression_leaves_no_output() {
  local dir="$(fresh_dir)"
  print "this is not an archive" >"$dir/NOTE.GZ"
  extract_in "$dir" NOTE.GZ
  assert_equals "$(print -l "$dir"/*(N:t))" "NOTE.GZ"
}

test_verbose_failure_is_a_failure() {
  local dir="$(fresh_dir)"
  print "this is not an archive" >"$dir/bad.tar.gz"
  extract_in "$dir" -v bad.tar.gz
  assert_failure "$RC"
}

test_verbose_lists_files() {
  local dir="$(fresh_dir)"
  print -r -- "$CONTENT" >"$dir/note.txt"
  tar cf "$dir/a.tar" -C "$dir" note.txt
  extract_in "$dir" --verbose a.tar
  assert_equals "$RC" 0 "$ERR"
  assert_contains "$OUT" "note.txt"
}

test_never_overwrites_when_decompressing_an_upper_case_name() {
  local dir="$(fresh_dir)"
  print new | gzip -c >"$dir/NOTE.GZ"
  print old >"$dir/NOTE"
  extract_in "$dir" NOTE.GZ
  assert_failure "$RC"
  assert_equals "$(<$dir/NOTE)" old "The existing file should be untouched"
  assert_file_exists "$dir/NOTE.GZ"
}

test_rar_uses_the_first_tool_available() {
  local dir="$(fresh_dir)" tool
  touch "$dir/a.rar"
  local -a tools=(bsdtar unar unrar)  # least preferred first
  for tool in $tools; do
    if [[ "$tool" != bsdtar ]] && [[ -x "/usr/bin/$tool" || -x "/bin/$tool" ]]; then
      skip "The system has its own $tool"
      return
    fi
  done

  mkdir "$WORK/rar-tools"
  local -a path=("$WORK/rar-tools" /usr/bin /bin)
  for tool in $tools; do
    stand_in "$WORK/rar-tools/$tool" <<<"echo \"$tool \$*\" >>'$WORK/calls'"
    rm -f "$WORK/calls"
    extract_in "$dir" a.rar
    assert_equals "$RC" 0 "$ERR"
    assert_match "$(<$WORK/calls)" "^$tool .*a\.rar\$"
  done
}

test_rar_failure_names_a_package_that_exists() {
  local dir="$(fresh_dir)"
  print "this is not an archive" >"$dir/bad.rar"
  local -a path=(/usr/bin /bin)
  if command -v unrar >/dev/null || command -v unar >/dev/null; then
    skip "The system has its own RAR tool"
    return
  fi
  extract_in "$dir" bad.rar
  assert_failure "$RC"
  assert_contains "$ERR" "brew install unar"
}

test_errors_go_to_stderr() {
  local dir="$(fresh_dir)"
  touch "$dir/unknown.xyz"

  extract_in "$dir" missing.zip
  assert_failure "$RC"
  assert_contains "$ERR" "not a valid file"
  assert_empty "$OUT"

  extract_in "$dir" unknown.xyz
  assert_failure "$RC"
  assert_contains "$ERR" "cannot be extracted"
  assert_empty "$OUT"

  extract_in "$dir" --no-such-option
  assert_failure "$RC"
  assert_contains "$ERR" "Unknown option: --no-such-option"
  assert_empty "$OUT"
}

# Without the library, extract would report installed tools as missing.
test_stops_when_the_library_does_not_load() {
  local dir="$(fresh_dir)"
  print -r -- "$CONTENT" >"$dir/note.txt"
  tar cf "$dir/a.tar" -C "$dir" note.txt
  rm "$dir/note.txt"

  DOTFILES="$WORK/nowhere" extract_in "$dir" a.tar
  assert_failure "$RC"
  assert_contains "$ERR" "extract: cannot load the dotfiles library"
  assert_empty "$OUT"
  assert_equals "$(print -l "$dir"/*(N:t))" "a.tar" "Nothing should be unpacked"
}

test_no_argument_shows_usage() {
  extract_in "$WORK"
  assert_failure "$RC"
  assert_contains "$OUT$ERR" "Usage:"
}

run_test_functions
rm -rf "$WORK"
run_tests
