#!/usr/bin/env zsh
# Test: every relative link in the Markdown files of the repository leads to a file.
# docs_readme_test.zsh checks the links to a heading.

TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
source "$TEST_DIR/lib/test_helpers.zsh"

# Print the relative links in the Markdown files of a repository that lead to no file, as
# "file: link". Code is left out, because it holds examples. A link also counts as broken when
# git ignores the file or spells it differently: it would not work on GitHub.
broken_links() {
  local repo="${1:A}" files links line file link target
  local -A exists
  local -a markdown
  files="$(git -C "$repo" ls-files -z --cached --others --exclude-standard)" || return
  for file in "${(@0)files}"; do
    [[ -e "$repo/$file" ]] || continue
    [[ "$file" == *.md ]] && markdown+=("$file")
    while [[ "$file" != . ]]; do
      exists[$file]=1
      file="${file:h}"
    done
  done

  markdown=("${(@)markdown:#(styleguide|test/fixtures)/*}")
  links="$(cd "$repo" && LC_ALL=C awk '
    FNR == 1 { fence = "" }
    fence != "" { if ($1 ~ "^" fence) fence = ""; next }
    /^[[:space:]]*(```|~~~)/ { fence = substr($1, 1, 3); next }
    {
      gsub(/`[^`]*`/, "code")
      if ($0 ~ /^ *\[[^]^][^]]*]:/) print FILENAME "\t" $2
      while (match($0, /([]][(]|(href|src)=")[^)"[:space:]]+/)) {
        link = substr($0, RSTART, RLENGTH)
        $0 = substr($0, RSTART + RLENGTH)
        sub(/^([]][(]|[a-z]+=")/, "", link)
        print FILENAME "\t" link
      }
    }
  ' "${markdown[@]}")" || return

  for line in "${(@f)links}"; do
    file="${line%%$'\t'*}"
    link="${line#*$'\t'}"
    [[ -z "$link" || "$link" == (*:*|//*|\#*) ]] && continue
    target="${link%%[?#]*}"
    [[ "$target" == /* ]] || target="${file:h}/$target"
    target="$repo/${target//\%20/ }"
    target="${target:a}"
    [[ "$target" == "$repo" || -n "${exists[${target#$repo/}]:-}" ]] || print -r -- "$file: $link"
  done
}

test_relative_links_lead_to_a_file() {
  [[ -e "$DOTFILES_DIR/.git" ]] || { skip "not a git checkout"; return; }
  local broken
  broken="$(broken_links "$DOTFILES_DIR")" || fail "the links cannot be read"
  [[ -z "$broken" ]] || fail "these links lead to no file:"$'\n'"$broken"
}

test_broken_links_are_noticed() {
  local links_repo="$TEST_TMP_DIR/links"
  local -a expected=("doc/README.md: "{gone-file.md,gone-image.png,gone-html.md,private.md} \
    "doc/README.md: "{Readme.md,gone-reference.md})
  mkdir -p "$links_repo/doc/with space"
  git -C "$links_repo" init -q --template=
  print private.md >"$links_repo/.gitignore"
  touch "$links_repo"/{README.md,doc/private.md,"doc/with space/a.md"}
  # Deleted, and not yet committed
  touch "$links_repo/doc/deleted.md"
  git -C "$links_repo" add doc/deleted.md && rm "$links_repo/doc/deleted.md"
  cat >"$links_repo/doc/README.md" <<'EOF'
[file](../README.md#top) [title](with%20space/a.md "Title") [`directory`](/doc/) [root](..)
[web](https://example.com/gone.md) [heading](#gone) `[code](gone.md)`
[reference]: ../README.md
[^1]: Footnote
```markdown
[code](gone.md)
```
[file](gone-file.md) and ![image](gone-image.png) <a href="gone-html.md">
[ignored](private.md) [other case](Readme.md)
[reference]: gone-reference.md
EOF
  assert_equals "$(broken_links "$links_repo")" "${(F)expected}"
}

run_test_functions
run_tests
