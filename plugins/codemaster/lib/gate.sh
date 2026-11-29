# Commit gate: recognises git commit in a Bash call and denies it while finish --status has open checks.

cm_gate_pre_tool_use() {
  local directory
  [ "$(cm_flat_get tool_name < "$CM_HOOK_INPUT_FLAT")" = "Bash" ] || return 0
  directory=$(cm_commit_directory "$CM_PROJECT_ROOT" "$(cm_flat_get tool_input/command < "$CM_HOOK_INPUT_FLAT")") || return 0
  [ -d "$directory" ] || return 0
  CM_PROJECT_ROOT=$(cd "$directory" && git rev-parse --show-toplevel 2>/dev/null) || return 0
  [ -n "$CM_PROJECT_ROOT" ] || return 0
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

function flush_word() {
  if (!inword) return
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
    else if (character == ";" || character == "\n" || (character == "&" && following == "&") || character == "|") {
      if ((character == "&" || character == "|") && following == character) position++
      if (end_segment()) exit 0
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
