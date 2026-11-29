# SessionStart: the count of open errors.

two_open_files() {
  local directory
  directory=$(prepared_repository)
  printf '%s\n' "$SIX_PARAMETERS" > "$directory/src/user/alpha.ts"
  printf '%s\n' "$SIX_PARAMETERS" > "$directory/src/user/beta.ts"
  stop_hook "$directory"
  printf '%s\n' "$directory"
}

test_session_start_counts_open_errors_of_unchanged_files() {
  local directory
  directory=$(two_open_files)
  session_hook "$directory"
  assert_equal 0 "$STATUS"
  assert_match '^codemaster: [0-9]+ open errors in 2 files on this branch; git commit is blocked until they are fixed\.$' "$OUTPUT"
  printf '\n' >> "$directory/src/user/beta.ts"
  session_hook "$directory"
  assert_match '^codemaster: [0-9]+ open errors in 1 files on this branch; git commit is blocked until they are fixed\.$' "$OUTPUT"
}

test_session_start_is_quiet_without_open_errors() {
  local directory
  directory=$(prepared_repository)
  session_hook "$directory"
  assert_not_contains "$OUTPUT" "open errors"
}

test_a_changed_config_makes_open_findings_stale() {
  local directory
  directory=$(two_open_files)
  printf '{"libraryDigest": false, "rules": {"max-params": "off"}}' > "$directory/.codemaster.json"
  session_hook "$directory"
  assert_not_contains "$OUTPUT" "open errors"
}

test_a_truncated_state_file_is_quiet_and_the_next_stop_rewrites_it() {
  local directory state current
  directory=$(two_open_files)
  state="$directory/.git/codemaster/open-findings.json"
  current=$(grep -o '"configHash": "[0-9a-f]*"' "$state")
  assert_match '^"configHash": "[0-9a-f]+"$' "$current"
  printf '{%s, "files": {"src/user/alpha.ts": {"hash": "%s", "errors": 3' "$current" "$(git -C "$directory" hash-object --no-filters src/user/alpha.ts)" > "$state"
  session_hook "$directory"
  assert_equal 0 "$STATUS"
  assert_not_contains "$OUTPUT" "open errors"
  printf '%s\n' "$SIX_PARAMETERS" | sed 's/sixParameters/gammaSix/' > "$directory/src/user/gamma.ts"
  stop_hook "$directory"
  session_hook "$directory"
  assert_match '^codemaster: [0-9]+ open errors in 1 files on this branch; git commit is blocked until they are fixed\.$' "$OUTPUT"
}

test_session_start_without_the_gate_points_to_finish() {
  local directory
  directory=$(prepared_repository '{"libraryDigest": false, "commitGate": false}')
  printf '%s\n' "$SIX_PARAMETERS" > "$directory/src/user/alpha.ts"
  stop_hook "$directory"
  session_hook "$directory"
  assert_equal 0 "$STATUS"
  assert_match '^codemaster: [0-9]+ open errors in 1 files on this branch; run /codemaster:finish before committing\.$' "$OUTPUT"
}
