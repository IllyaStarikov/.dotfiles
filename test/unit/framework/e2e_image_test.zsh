#!/usr/bin/env zsh
# Tests what a local `docker build` puts into the e2e images, which copy the whole checkout.
#
# The docker command applies .dockerignore itself and sends the result to the daemon as a tar
# archive. A stand-in for the daemon keeps that archive, so no Docker has to run.

source "$DOTFILES_DIR/test/lib/test_helpers.zsh"

command -v docker >/dev/null || skip_file "docker is not installed"
command -v python3 >/dev/null || skip_file "python3 is not installed"
git -C "$DOTFILES_DIR" rev-parse --git-dir &>/dev/null \
  || skip_file "$DOTFILES_DIR is not a git checkout"

readonly CONTEXT="$TEST_TMP_DIR/context"
readonly ARCHIVE="$TEST_TMP_DIR/context.tar"

# One or more files of every private or generated kind. Those in .gitignore come on top.
readonly -a LEFT_OUT=(
  .dotfiles.private/{config/hosts.json,.git/HEAD}
  .claude/settings.json src/.claude/settings.json src/tool/settings.local.json .remember/now.md
  .env config/.env.local
  dotfiles_bugreport_20260101_000000.tar.gz bugreport_20260101_000000/system/info.txt
  nvim.log src/tool/debug.log test/logs/e2e_1/test.log test/reports/1.txt test/test-results.xml
  src/tool/{__pycache__,.pytest_cache,.ruff_cache,tool.egg-info}/1 .DS_Store src/.DS_Store
)

# Answers every request, and writes the body of a POST request to the file in argv[1].
readonly DAEMON='
import http.server, sys

class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def answer(self):
        self.send_response(200)
        self.send_header("Api-Version", "1.44")
        self.send_header("Content-Length", "2")
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(b"{}")

    do_GET = do_HEAD = answer

    def do_POST(self):
        with open(sys.argv[1], "wb") as archive:
            while size := int(self.rfile.readline(), 16):
                archive.write(self.rfile.read(size))
                self.rfile.readline()
            self.rfile.readline()
        self.answer()

    def log_message(self, *args):
        pass

server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
print(server.server_port, flush=True)
server.serve_forever()'

# Print the files that docker sends to the daemon for an image, sorted. Fails if it sends nothing.
# Usage: sent_files <context> <Dockerfile below it>
sent_files() {
  local port rc=0
  rm -f "$ARCHIVE"
  coproc python3 -I -c "$DAEMON" "$ARCHIVE"
  local daemon=$!
  read -r -t 60 port <&p || { kill $daemon; return 1; }
  # Only the older builder sends the whole context at once.
  env -u DOCKER_CONTEXT DOCKER_HOST="tcp://127.0.0.1:$port" DOCKER_BUILDKIT=0 \
    DOCKER_CONFIG="$TEST_TMP_DIR/docker-config" \
    docker build -f "$1/$2" "$1" >"$TEST_TMP_DIR/build.log" 2>&1 || rc=$?
  kill $daemon
  [[ $rc -eq 0 && -s "$ARCHIVE" ]] || return 1
  tar -tf "$ARCHIVE" | grep -v '/$' | LC_ALL=C sort
}

# Create empty files below the context. Usage: add_files <path>...
add_files() {
  mkdir -p "$CONTEXT/"${(u)^@:h}
  (cd "$CONTEXT" && print -rN -- "$@" | xargs -0 touch)
}

# Print a file that git ignores because of each pattern in .gitignore, and for a pattern that
# applies to files in every directory another one further down.
ignored_files() {
  local pattern
  for pattern in ${(f)"$(<"$DOTFILES_DIR/.gitignore")"}; do
    [[ "$pattern" == [\#!]* ]] && continue
    pattern="${${pattern#\*\*/}//\*/1}"
    [[ "$pattern" == */* ]] || print -r -- "src/tool/$pattern"
    [[ "$pattern" == */ ]] && pattern+=file
    print -r -- "$pattern"
  done
}

test_images_contain_the_tracked_files_and_nothing_private() {
  local sent expected minimal="$TEST_TMP_DIR/minimal"
  mkdir "$minimal"
  touch "$minimal/Dockerfile"
  if [[ "$(sent_files "$minimal" Dockerfile)" != Dockerfile ]]; then
    skip "this docker has no builder that sends files by itself: $(<"$TEST_TMP_DIR/build.log")"
    return
  fi

  # A submodule is listed as a file, which is good enough here.
  local -a tracked=("${(@0)$(git -C "$DOTFILES_DIR" ls-files -z)}")
  tracked=("${(@)tracked:#(|.dockerignore)}")
  add_files "${tracked[@]}" .git/HEAD "${LEFT_OUT[@]}" "${(@f)$(ignored_files)}"
  cp "$DOTFILES_DIR/.dockerignore" "$CONTEXT/" || { fail "There is no .dockerignore"; return; }

  sent="$(sent_files "$CONTEXT" test/e2e/Dockerfile.ubuntu)" \
    || { fail "docker build failed: $(<"$TEST_TMP_DIR/build.log")"; return; }
  expected="$(print -rl -- .dockerignore .git/HEAD "${tracked[@]}" | LC_ALL=C sort)"
  assert_equals "$(LC_ALL=C comm -13 <(print -r -- "$expected") <(print -r -- "$sent"))" "" \
    "in the images although git does not track it"
  assert_equals "$(LC_ALL=C comm -23 <(print -r -- "$expected") <(print -r -- "$sent"))" "" \
    "tracked but not in the images"
}

# A line that no private or generated file needs would only hide a file that somebody adds.
test_every_line_keeps_something_out() {
  local repo="$TEST_TMP_DIR/repo"
  git init -q --template= "$repo"
  # Git reads these lines like docker does, once those without a slash are tied to the top.
  sed -n 's|^[^#]|/&|p' "$DOTFILES_DIR/.dockerignore" >"$repo/.gitignore"

  # Prints <source>:<number>:<line><tab><file> for each file that a line applies to.
  local used="$(
    { print -rl -- "${LEFT_OUT[@]}"; ignored_files } \
      | git -C "$repo" -c core.excludesFile=/dev/null check-ignore --stdin -v \
      | cut -f1 | cut -d: -f3-
  )"
  assert_empty "$(grep -vxF -e "$used" "$repo/.gitignore")" \
    "no file in LEFT_OUT or .gitignore needs these lines of .dockerignore"
}

run_test_functions
run_tests
