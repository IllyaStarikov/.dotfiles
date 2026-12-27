#!/usr/bin/env zsh
# Behavioral tests for scratchpad: run it with a stand-in editor and a private
# temp directory, and look at the files it opens.

source "$(dirname "$0")/../../lib/test_helpers.zsh"

SCRIPT_PATH="$DOTFILES_DIR/src/scripts/scratchpad"
WORK="$(mktemp -d "$TEST_TMP_DIR/scratchpad.XXXXXX")"
SCRATCH_DIR="$WORK/scratch"
mkdir -p "$SCRATCH_DIR" "$WORK/bin"

# An editor that writes to the file it is given
print -r -- '#!/bin/sh
echo "note" >"$1"' >"$WORK/bin/writing-editor"
chmod +x "$WORK/bin/writing-editor"

# An editor that writes its arguments to the last one
print -r -- '#!/bin/sh
for file in "$@"; do :; done
printf "%s\n" "$@" >"$file"' >"$WORK/bin/listing-editor"
chmod +x "$WORK/bin/listing-editor"

# Usage: scratch <editor> [argument]...
# Sets REPLY to the output and `files` to the names of the files created. Returns
# the status of scratchpad.
scratch() {
  local editor="$1"
  shift
  rm -f "$SCRATCH_DIR"/*(N)
  local rc=0
  REPLY="$(EDITOR="$editor" TMPDIR="${TMPDIR_VALUE:-$SCRATCH_DIR}" "$SCRIPT_PATH" "$@" 2>&1)" \
    || rc=$?
  files=("$SCRATCH_DIR"/*(N:t))
  return $rc
}

test_script_exists() {
  assert_file_executable "$SCRIPT_PATH" "scratchpad script should be executable"
}

test_opens_a_file_in_the_editor() {
  local -a files
  scratch "$WORK/bin/writing-editor"
  assert_success $? "$REPLY"
  assert_equals "${#files}" 1 "Should create one file in TMPDIR"
  assert_equals "$(<$SCRATCH_DIR/$files[1])" note "The editor should get the file"
  assert_contains "$REPLY" "saved at: $SCRATCH_DIR/$files[1]" "Should say where the file is"
}

test_adds_the_extension() {
  local -a files
  scratch "$WORK/bin/writing-editor" py
  assert_match "$files[1]" '^[^.]+\.py$' "Should end in .py"
  scratch "$WORK/bin/writing-editor"
  assert_not_contains "$files[1]" "." "Should have no extension by default"
}

test_names_are_unique() {
  local -a files
  local first
  scratch "$WORK/bin/writing-editor"
  first="$files[1]"
  assert_not_empty "$first"
  scratch "$WORK/bin/writing-editor"
  assert_not_equals "$files[1]" "$first" "Two runs should use different names"
}

test_reports_an_unsaved_file() {
  local -a files
  scratch true
  assert_equals "${#files}" 0 "Should leave no file behind"
  assert_contains "$REPLY" "empty or not saved"
}

test_editor_can_have_arguments() {
  local -a files
  scratch "$WORK/bin/listing-editor --wait '--title=a b'"
  assert_success $? "$REPLY"
  assert_equals "$(<$SCRATCH_DIR/$files[1])" "--wait
--title=a b
$SCRATCH_DIR/$files[1]"
}

test_editor_path_can_have_a_space() {
  local -a files
  mkdir -p "$WORK/my editors"
  cp "$WORK/bin/writing-editor" "$WORK/my editors/editor"
  scratch "$WORK/my editors/editor"
  assert_success $? "$REPLY"
  assert_equals "${#files}" 1 "$REPLY"
}

test_a_failing_editor_fails_scratchpad() {
  local -a files
  scratch "$WORK/bin/no-such-editor --wait"
  assert_equals $? 127 "$REPLY"
  assert_contains "$REPLY" "Cannot run the editor"
  assert_not_contains "$REPLY" "empty or not saved"
  scratch "sh -c 'exit 3'"
  assert_equals $? 3 "$REPLY"
}

test_the_path_has_no_double_slash() {
  local -a files
  local TMPDIR_VALUE="$SCRATCH_DIR/"
  scratch "$WORK/bin/writing-editor"
  assert_contains "$REPLY" "saved at: $SCRATCH_DIR/$files[1]"
}

test_help_does_not_open_the_editor() {
  local -a files
  scratch "$WORK/bin/writing-editor" --help
  assert_contains "$REPLY" "Usage:"
  assert_equals "${#files}" 0 "Should not create a file"
}

test_unknown_option_does_not_open_the_editor() {
  local -a files
  local rc
  scratch "$WORK/bin/writing-editor" --no-such-option
  rc=$?
  assert_failure "$rc"
  assert_contains "$REPLY" "Unknown option: --no-such-option"
  assert_equals "${#files}" 0 "Should not create a file"
}

run_test_functions
rm -rf "$WORK"
run_tests
