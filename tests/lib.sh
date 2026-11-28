# Test helpers, sourced by tests/run.sh. Bash 3.2 compatible.

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PLUGIN_ROOT="$REPO_ROOT/plugins/codemaster"
CODEMASTER="$PLUGIN_ROOT/cli/codemaster.sh"

fail() {
  printf '    %s\n' "$*" >&2
  exit 1
}

assert_equal() {
  [ "$1" = "$2" ] || fail "expected [$1] got [$2]${3:+ ($3)}"
}

assert_contains() {
  case "$1" in
    *"$2"*) ;;
    *) fail "expected to find [$2] in: $1" ;;
  esac
}

assert_not_contains() {
  case "$1" in
    *"$2"*) fail "did not expect [$2] in: $1" ;;
  esac
}

assert_match() {
  printf '%s\n' "$2" | grep -E -q -- "$1" || fail "expected a line matching [$1] in: $2"
}

assert_no_match() {
  if printf '%s\n' "$2" | grep -E -q -- "$1"; then
    fail "did not expect a line matching [$1] in: $2"
  fi
}

assert_file() {
  [ -f "$1" ] || fail "expected file $1"
}

assert_no_file() {
  [ ! -e "$1" ] || fail "did not expect file $1"
}

# Runs the CLI in a folder: run_in <dir> <arguments...>; sets STATUS and OUTPUT (stdout), ERRORS (stderr).
run_in() {
  local directory="$1"
  shift
  OUTPUT=$(cd "$directory" && "$CODEMASTER" "$@" 2> "$TEST_TMP/stderr")
  STATUS=$?
  ERRORS=$(cat "$TEST_TMP/stderr")
}

copy_fixture() {
  local directory
  directory=$(mktemp -d "$TEST_TMP/fixture.XXXXXX")
  cp -R "$REPO_ROOT/tests/fixtures/$1/." "$directory/"
  if [ -d "$directory/fake_modules" ]; then
    mv "$directory/fake_modules" "$directory/node_modules"
    if [ -d "$directory/node_modules/.bin" ]; then
      chmod +x "$directory/node_modules/.bin/"*
    fi
  fi
  printf '%s\n' "$directory"
}

git_in() {
  git -C "$1" -c user.email=test@example.com -c user.name=test -c commit.gpgsign=false "${@:2}" > /dev/null 2>&1
}

# init_repository <dir> [no-commit]: a repository on branch "work" forked from "main".
init_repository() {
  git_in "$1" init -q -b main 2>/dev/null || {
    git_in "$1" init -q
    git_in "$1" checkout -q -b main
  }
  if [ "${2:-}" != "no-commit" ]; then
    git_in "$1" add -A
  fi
  git_in "$1" commit -q --allow-empty -m base
  git_in "$1" checkout -q -b work
}

# "rule file:line" for each finding line of check's plain output, sorted.
triples() {
  printf '%s\n' "$1" | awk '$1 == "error" || $1 == "warning" { if ($2 != "parse") print $2, $3 }' | LC_ALL=C sort
}

stop_hook() {
  local directory="$1" active="${2:-false}"
  OUTPUT=$(printf '{"cwd": "%s", "stop_hook_active": %s}' "$directory" "$active" | "$CODEMASTER" hook-stop 2> "$TEST_TMP/stderr")
  STATUS=$?
  ERRORS=$(cat "$TEST_TMP/stderr")
}

# The "reason" of a hook decision, unescaped enough for matching.
hook_reason() {
  printf '%s' "$1" | sed -e 's/^{"decision":"block","reason":"//' -e 's/"}$//' -e 's/\\n/\
/g' -e 's/\\"/"/g'
}

skip() {
  printf '%s\n' "$*" >&2
  exit 77
}

# A TypeScript function with one parameter over the limit.
SIX_PARAMETERS='export function sixParameters(first: number, second: number, third: number, fourth: number, fifth: number, sixth: number) { return first; }'

# prepared_repository [config|none|default]: the modular fixture on branch "work"; default config turns the digest off.
prepared_repository() {
  local directory
  directory=$(copy_fixture modular)
  init_repository "$directory"
  if [ "${1:-default}" = "default" ]; then
    printf '{"libraryDigest": false}' > "$directory/.codemaster.json"
  elif [ "$1" != "none" ]; then
    printf '%s' "$1" > "$directory/.codemaster.json"
  fi
  printf '%s\n' "$directory"
}

# A JSON string literal for any text.
json_string() {
  printf '%s' "$1" | awk 'BEGIN { RS = "\001" } { text = $0 } END { gsub(/\\/, "\\\\", text); gsub(/"/, "\\\"", text); gsub(/\n/, "\\n", text); gsub(/\t/, "\\t", text); printf "\"%s\"", text }'
}

# gate_hook <dir> <command>: the PreToolUse hook on a Bash call; sets STATUS, OUTPUT, ERRORS.
gate_hook() {
  OUTPUT=$(printf '{"cwd": %s, "hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": {"command": %s}}' "$(json_string "$1")" "$(json_string "$2")" | "$CODEMASTER" hook-pre-tool-use 2> "$TEST_TMP/stderr")
  STATUS=$?
  ERRORS=$(cat "$TEST_TMP/stderr")
}

# edit_hook <dir> <file_path> [tool]: the PostToolUse hook after an Edit; sets STATUS, OUTPUT, ERRORS.
edit_hook() {
  OUTPUT=$(printf '{"cwd": %s, "hook_event_name": "PostToolUse", "tool_name": "%s", "tool_input": {"file_path": %s}}' "$(json_string "$1")" "${3:-Edit}" "$(json_string "$2")" | "$CODEMASTER" hook-post-tool-use 2> "$TEST_TMP/stderr")
  STATUS=$?
  ERRORS=$(cat "$TEST_TMP/stderr")
}

# session_hook <dir>: the SessionStart hook; sets STATUS, OUTPUT.
session_hook() {
  OUTPUT=$(printf '{"cwd": %s}' "$(json_string "$1")" | "$CODEMASTER" hook-session-start 2> "$TEST_TMP/stderr")
  STATUS=$?
}

# The value of a string field ("additionalContext", "permissionDecisionReason") with \n and \" unescaped.
hook_field() {
  printf '%s' "$1" | sed -e "s/.*\"$2\":\"//" -e 's/"}}$//' -e 's/\\n/\
/g' -e 's/\\"/"/g'
}

# A clean module with a function and its mirror test, for gate and finish tests.
add_clean_module() {
  printf 'export function addTwo(value: number): number {\n  return value + 2;\n}\n' > "$1/src/user/add.ts"
  mkdir -p "$1/tests/user"
  printf "import { addTwo } from '../../src/user/add';\n" > "$1/tests/user/add.test.ts"
}
