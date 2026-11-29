# Edit hook: the findings of one file after Write, Edit or MultiEdit, as additional context.

CM_EDIT_LINES_LIMIT=10

cm_edit_post_tool_use() {
  local path errors warnings title text
  [ "$CM_CFG_HOOK" = "true" ] || return 0
  [ "$(cm_cfg editCheck)" = "true" ] || return 0
  cm_is_repository || return 0
  path=$(cm_flat_get tool_input/file_path < "$CM_HOOK_INPUT_FLAT")
  path=$(cm_edit_project_path "$path")
  [ -n "$path" ] || return 0
  printf '%s\n' "$path" | cm_select_sources > "$CM_TMP/edit.files"
  [ -s "$CM_TMP/edit.files" ] || return 0
  cm_edit_locate_ast_grep || return 0
  cm_run_checks "$CM_TMP/edit.files" ""
  cm_report text | grep -E '^(error|warning) ' > "$CM_TMP/edit.lines"
  [ -s "$CM_TMP/edit.lines" ] || return 0
  errors=$(grep -c '^error ' "$CM_TMP/edit.lines")
  warnings=$(grep -c '^warning ' "$CM_TMP/edit.lines")
  title="codemaster found $errors errors, $warnings warnings in $path:"
  text=$(cm_capped "$title" "$CM_TMP/edit.lines" "$CM_EDIT_LINES_LIMIT" | cm_single_line)
  printf '{"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":%s}}\n' "$(cm_json_quote "$text")"
  return 0
}

# The path relative to the project; empty when it is outside the project.
cm_edit_project_path() {
  local path="$1" physical
  case "$path" in
    '') return 0 ;;
    /* | [A-Za-z]:*) ;;
    *)
      printf '%s\n' "${path#./}"
      return 0
      ;;
  esac
  physical=$(cd "$CM_PROJECT_ROOT" && pwd -P)
  case "$path" in
    "$CM_PROJECT_ROOT"/*) printf '%s\n' "${path#"$CM_PROJECT_ROOT"/}" ;;
    "$physical"/*) printf '%s\n' "${path#"$physical"/}" ;;
  esac
  return 0
}

# Sets CM_AST_GREP from what is already there; unlike cm_ensure_ast_grep it never downloads.
cm_edit_locate_ast_grep() {
  [ -n "${CM_AST_GREP:-}" ] && return 0
  if [ -n "${CODEMASTER_AST_GREP:-}" ]; then
    CM_AST_GREP="$CODEMASTER_AST_GREP"
  elif [ -x "$(cm_installed_binary)" ]; then
    CM_AST_GREP=$(cm_installed_binary)
  else
    CM_AST_GREP=$(cm_path_ast_grep) || return 1
  fi
  return 0
}
