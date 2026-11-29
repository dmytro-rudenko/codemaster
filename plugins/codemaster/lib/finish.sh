# finish: what is still open before a commit (errors, tournament, libraries, coverage) and the coverage confirmation.

CM_FINISH_FILE="finish-done.json"

# Changed manifests on the branch, existing or deleted: one path per line.
cm_finish_changed_manifests() {
  cm_changed_paths | cm_awk '{ name = $0; sub(/^.*\//, "", name) } name == "package.json" && $0 !~ /(^|\/)(node_modules|\.git)\// { print }'
}

# "name<TAB>value" of dependencies (and devDependencies with libraryDigestDev) in a flat manifest on stdin.
cm_finish_dependency_pairs() {
  local sections="dependencies"
  [ "$(cm_cfg libraryDigestDev)" = "true" ] && sections="dependencies devDependencies"
  cm_awk -F '\t' -v sections=" $sections " '
    {
      split($1, parts, "/")
      if (index(sections, " " parts[1] " ") == 0 || parts[2] == "" || parts[3] != "") next
      key = parts[2]; gsub(/%2F/, "/", key); gsub(/%09/, "\t", key); gsub(/%25/, "%", key)
      if (key !~ /^@types\//) print key "\t" $3
    }'
}

# Number of add/stale lines for packages added or changed in a manifest changed on the branch, plus every remove line.
cm_finish_library_count() {
  local manifest base
  [ "$(cm_cfg libraryDigest)" = "true" ] || { printf '0\n'; return 0; }
  cm_finish_changed_manifests > "$CM_TMP/finish.manifests"
  [ -s "$CM_TMP/finish.manifests" ] || { printf '0\n'; return 0; }
  base=$(cm_diff_base)
  cm_library_diff 1000000
  : > "$CM_TMP/finish.wanted"
  while IFS= read -r manifest; do
    [ -f "$CM_PROJECT_ROOT/$manifest" ] || continue
    cm_json_flat "$CM_PROJECT_ROOT/$manifest" 2>/dev/null | cm_finish_dependency_pairs | LC_ALL=C sort -u > "$CM_TMP/finish.now"
    : > "$CM_TMP/finish.before"
    if [ -n "$base" ] && cm_git show "$base:./$manifest" > "$CM_TMP/finish.base.json"; then
      cm_json_flat "$CM_TMP/finish.base.json" 2>/dev/null | cm_finish_dependency_pairs | LC_ALL=C sort -u > "$CM_TMP/finish.before"
    fi
    LC_ALL=C comm -23 "$CM_TMP/finish.now" "$CM_TMP/finish.before" | cut -f 1 >> "$CM_TMP/finish.wanted"
  done < "$CM_TMP/finish.manifests"
  cm_awk -v wanted="$CM_TMP/finish.wanted" '
    BEGIN { while ((getline line < wanted) > 0) name[line] = 1 }
    ($1 == "add" || $1 == "stale") && ($2 in name) { count++ }
    $1 == "remove" { count++ }
    END { print count + 0 }' "$CM_TMP/libraries.diff"
}

# Hash of "path<TAB>blob" of changed module and single-file-module files with a function; reads $CM_TMP/parsed.roles.
cm_finish_coverage_hash() {
  cm_awk -F '\t' '($2 == "module" || $2 == "single-file-module") && $6 != "-" && $6 + 0 > 0 { print $1 }' "$CM_TMP/parsed.roles" |
    LC_ALL=C sort -u | while IFS= read -r path; do
      printf '%s\t%s\n' "$path" "$(cm_hash_file "$CM_PROJECT_ROOT/$path")"
    done | git hash-object --stdin 2>/dev/null
}

# The coverage hash confirmed by "finish --done", or nothing.
cm_finish_confirmed_hash() {
  local directory
  directory=$(cm_state_directory) || return 0
  cm_json_flat "$directory/$CM_FINISH_FILE" 2>/dev/null | cm_flat_get coverageHash
}

# Prints a status line per open check (errors, tournament, libraries, coverage); 0 when none is open, 1 otherwise, 2 without ast-grep.
cm_finish_status() {
  local error_count candidate_count library_count open=0
  cm_ensure_ast_grep 2>/dev/null || return 2
  cm_changed_paths | cm_select_sources > "$CM_TMP/finish.files"
  cm_changed_paths | cm_select_styles > "$CM_TMP/finish.styles"
  cm_run_checks "$CM_TMP/finish.files" "$CM_TMP/finish.styles"
  cm_report text | grep '^error ' > "$CM_TMP/finish.errors"
  error_count=$(grep -c . "$CM_TMP/finish.errors")
  if [ "$error_count" -gt 0 ]; then
    printf 'errors %s: %s\n' "$error_count" "$(sed -n 1p "$CM_TMP/finish.errors")"
    sed -n '2,10p' "$CM_TMP/finish.errors"
    open=1
  fi
  candidate_count=$(cm_find_candidates "$CM_TMP/finish.files" 2>/dev/null | grep -c .)
  if [ "$candidate_count" -gt 0 ]; then
    printf 'tournament %s candidates\n' "$candidate_count"
    open=1
  fi
  library_count=$(cm_finish_library_count)
  if [ "${library_count:-0}" -gt 0 ]; then
    printf 'libraries %s to write or prune\n' "$library_count"
    open=1
  fi
  CM_FINISH_COVERAGE_HASH=$(cm_finish_coverage_hash)
  if [ "$CM_FINISH_COVERAGE_HASH" != "$(printf '' | git hash-object --stdin)" ] &&
    [ "$CM_FINISH_COVERAGE_HASH" != "$(cm_finish_confirmed_hash)" ]; then
    printf 'coverage not confirmed for the current module files\n'
    open=1
  fi
  return "$open"
}

cm_finish_report_status() {
  local status=0 open_count
  cm_finish_status > "$CM_TMP/finish.out" || status=$?
  if [ "$status" -eq 2 ]; then
    cm_stderr "codemaster: ast-grep is not available"
    return 1
  fi
  cat "$CM_TMP/finish.out"
  open_count=$(grep -c -E '^(errors|tournament|libraries|coverage) ' "$CM_TMP/finish.out")
  if [ "$open_count" -eq 0 ]; then
    printf 'finish: clean\n'
    return 0
  fi
  printf 'finish: %s open\n' "$open_count"
  return 1
}

cm_finish_confirm() {
  local status=0 directory
  cm_finish_status > "$CM_TMP/finish.out" || status=$?
  if [ "$status" -eq 2 ]; then
    cm_stderr "codemaster: ast-grep is not available"
    return 1
  fi
  if grep -q -E '^(errors|tournament|libraries) ' "$CM_TMP/finish.out"; then
    grep -v '^coverage ' "$CM_TMP/finish.out"
    return 1
  fi
  directory=$(cm_state_directory) || return 1
  printf '{"coverageHash": "%s"}\n' "$CM_FINISH_COVERAGE_HASH" | cm_write_atomic "$directory/$CM_FINISH_FILE" || return 1
  printf 'finish: coverage confirmed\n'
}

cm_finish_command() {
  if ! cm_is_repository; then
    printf 'codemaster: not a git repository\n'
    return 2
  fi
  case "${1:---status}" in
    --status) cm_finish_report_status ;;
    --done) cm_finish_confirm ;;
    *)
      cm_stderr "usage: codemaster finish [--status|--done]"
      return 2
      ;;
  esac
}
