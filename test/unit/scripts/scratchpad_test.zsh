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

# Usage: scratch <editor> [argument]...
# Sets REPLY to the output and `files` to the names of the files created.
scratch() {
  local editor="$1"
  shift
  rm -f "$SCRATCH_DIR"/*(N)
  REPLY="$(EDITOR="$editor" TMPDIR="$SCRATCH_DIR" "$SCRIPT_PATH" "$@" 2>&1)" || return
  files=("$SCRATCH_DIR"/*(N:t))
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

test_help_does_not_open_the_editor() {
  local -a files
  scratch "$WORK/bin/writing-editor" --help
  assert_contains "$REPLY" "Usage:"
  assert_equals "${#files}" 0 "Should not create a file"
}

run_test_functions
rm -rf "$WORK"
run_tests
