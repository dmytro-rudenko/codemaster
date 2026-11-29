# Commit gate: recognises git commit in a Bash call and denies it while finish --status has open checks.

cm_gate_pre_tool_use() {
  local directory
  [ "$(cm_flat_get tool_name < "$CM_HOOK_INPUT_FLAT")" = "Bash" ] || return 0
  directory=$(cm_commit_directory "$CM_PROJECT_ROOT" "$(cm_flat_get tool_input/command < "$CM_HOOK_INPUT_FLAT")") || return 0
  [ -d "$directory" ] || return 0
  CM_PROJECT_ROOT=$(cm_gate_project_root "$directory") || return 0
  cm_config_load "$CM_PROJECT_ROOT" || return 0
  CM_DIFF_BASE_DONE=
  CM_LAYOUT=
  [ "$CM_CFG_HOOK" = "true" ] && [ "$(cm_cfg commitGate)" = "true" ] || return 0
  cm_gate_operation_in_progress && return 0
  cm_finish_status > "$CM_TMP/gate.out" 2>/dev/null && return 0
  [ $? -eq 2 ] && return 0
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":%s}}\n' "$(cm_json_quote "$(printf 'codemaster: git commit is blocked. Run the codemaster:finish skill (/codemaster:finish).\n'; cm_single_line < "$CM_TMP/gate.out")")"
  return 0
}

# The nearest folder at or above <directory>, up to the git top level, that holds .codemaster.json; else the top level.
cm_gate_project_root() {
  local directory top
  top=$(cd "$1" && git rev-parse --show-toplevel 2>/dev/null) || return 1
  [ -n "$top" ] || return 1
  directory=$(cd "$1" && pwd -P) || return 1
  while [ "$directory" != "$top" ]; do
    case "$directory" in
      "$top"/*) ;;
      *) break ;;
    esac
    if [ -f "$directory/.codemaster.json" ]; then
      printf '%s\n' "$directory"
      return 0
    fi
    directory=${directory%/*}
  done
  printf '%s\n' "$top"
}

# Returns 0 while a merge, rebase, cherry-pick or revert is in progress in CM_PROJECT_ROOT.
cm_gate_operation_in_progress() {
  local name path
  for name in MERGE_HEAD rebase-merge rebase-apply CHERRY_PICK_HEAD REVERT_HEAD; do
    path=$(cm_git rev-parse --git-path "$name") || continue
    (cd "$CM_PROJECT_ROOT" && [ -e "$path" ]) && return 0
  done
  return 1
}

# The awk program behind cm_commit_directory: splits a Bash command into segments and words outside quotes.
cm_commit_detect_program() {
  cat <<'AWK'
{ text = text $0 }

function joined(base, path) {
  if (path ~ /^\//) return path
  if (base ~ /\/$/) return base path
  return base "/" path
}

function first_command_word(    i) {
  for (i = 1; i <= count; i++) if (words[i] !~ /^[A-Za-z_][A-Za-z0-9_]*=/) return i
  return count + 1
}

function inspect_segment(    i, target) {
  i = first_command_word()
  sub(/^[({]+/, "", words[i])
  if (words[i] == "" && i < count) i++
  if (words[i] == "cd") {
    if (i < count) directory = joined(directory, words[i + 1])
    return 0
  }
  if (words[i] != "git") return 0
  target = directory
  for (i++; i <= count; i++) {
    if (words[i] == "-C") target = joined(target, words[++i])
    else if (words[i] == "-c") i++
    else if (words[i] !~ /^-/) break
  }
  if (words[i] != "commit") return 0
  print target
  return 1
}

# Reads the delimiter after "<<" from start; queues it and returns the position of its last character.
function read_heredoc(start,    strip, delimiter, letter, mark) {
  flush_word()
  strip = 0
  if (substr(text, start, 1) == "-") { strip = 1; start++ }
  while (substr(text, start, 1) == " " || substr(text, start, 1) == "\t") start++
  delimiter = ""
  mark = ""
  for (; start <= size; start++) {
    letter = substr(text, start, 1)
    if (mark != "") { if (letter == mark) mark = ""; else delimiter = delimiter letter }
    else if (letter == "'" || letter == "\"") mark = letter
    else if (letter == "\\") delimiter = delimiter substr(text, ++start, 1)
    else if (letter ~ /[ \t\r\n;&|<>()]/) break
    else delimiter = delimiter letter
  }
  if (delimiter != "") { pending[++pendings] = delimiter; stripping[pendings] = strip }
  return start - 1
}

# Skips the heredoc bodies that follow the newline at "at"; returns the position of the last newline skipped.
function skip_heredoc_bodies(at,    i, finish, line) {
  for (i = 1; i <= pendings; i++) {
    while (at < size) {
      finish = index(substr(text, at + 1), "\n")
      line = finish ? substr(text, at + 1, finish - 1) : substr(text, at + 1)
      at = finish ? at + finish : size
      if (stripping[i]) sub(/^\t+/, "", line)
      if (line == pending[i]) break
    }
  }
  pendings = 0
  return at
}

function flush_word() {
  if (!inword) return
  sub(/[)}]+$/, "", word)
  words[++count] = word
  word = ""
  inword = 0
}

function end_segment(    i, found) {
  flush_word()
  found = inspect_segment()
  for (i = 1; i <= count + 1; i++) delete words[i]
  count = 0
  return found
}

END {
  directory = cwd
  size = length(text)
  for (position = 1; position <= size; position++) {
    character = substr(text, position, 1)
    following = substr(text, position + 1, 1)
    if (quote != "" && character == quote) quote = ""
    else if (quote == "\"" && character == "\\") word = word substr(text, ++position, 1)
    else if (quote != "") word = word character
    else if (character == "'" || character == "\"") { quote = character; inword = 1 }
    else if (character == "\\") { if (following != "\n") word = word following; inword = 1; position++ }
    else if (character == " " || character == "\t" || character == "\r") flush_word()
    else if (character == "<" && following == "<" && substr(text, position + 2, 1) != "<") position = read_heredoc(position + 2)
    else if (character == ";" || character == "\n" || (character == "&" && following == "&") || character == "|") {
      if ((character == "&" || character == "|") && following == character) position++
      if (end_segment()) exit 0
      if (character == "\n" && pendings > 0) position = skip_heredoc_bodies(position)
    }
    else { word = word character; inword = 1 }
  }
  exit (end_segment() ? 0 : 1)
}
AWK
}

# cm_commit_directory <cwd> <command>
# Prints the absolute directory of the first git commit in the command and returns 0; returns 1 with no output otherwise.
cm_commit_directory() {
  printf '%s' "$2" | cm_awk -v cwd="$1" -v RS="\001" "$(cm_commit_detect_program)"
}
