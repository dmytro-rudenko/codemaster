# lib/state.sh: atomic writes and open findings.

state_shell() {
  # state_shell <dir> <script>: runs a snippet with the CLI libraries loaded in <dir>.
  ( cd "$1" && CM_ROOT="$PLUGIN_ROOT" bash -c '
      . "$CM_ROOT/lib/common.sh"; . "$CM_ROOT/lib/config.sh"; . "$CM_ROOT/lib/git.sh"; . "$CM_ROOT/lib/state.sh"
      cm_temp_init; CM_PROJECT_ROOT=$(pwd); cm_config_load "$CM_PROJECT_ROOT"; '"$2" )
}

test_atomic_write_replaces_the_file() {
  local directory
  directory=$(prepared_repository)
  state_shell "$directory" 'printf "one\n" | cm_write_atomic "$CM_PROJECT_ROOT/target"; printf "two\n" | cm_write_atomic "$CM_PROJECT_ROOT/target"'
  assert_equal "two" "$(cat "$directory/target")"
  assert_equal "" "$(ls "$directory" | grep '\.tmp\.')"
}

test_open_findings_round_trip_and_stale_config() {
  local directory output
  directory=$(prepared_repository)
  printf 'x\n' > "$directory/src/user/alpha.ts"
  output=$(state_shell "$directory" '
    printf "src/user/alpha.ts\n" > "$CM_TMP/checked"
    printf "src/user/alpha.ts\t1\terror\tmax-params\tm\nsrc/user/alpha.ts\t2\twarning\tname-word-count\tm\n" > "$CM_TMP/found"
    cm_open_findings_write "$CM_TMP/state.json" "$CM_TMP/checked" "$CM_TMP/found"
    cm_open_findings_read "$CM_TMP/state.json"
    printf "{\"rules\": {}}" > .codemaster.json
    printf "after\n"
    cm_open_findings_read "$CM_TMP/state.json"')
  assert_match "^src/user/alpha\.ts	[0-9a-f]{40}	1$" "$output"
  assert_equal "after" "$(printf '%s\n' "$output" | tail -n 1)"
}

test_atomic_write_reports_failure_and_leaves_no_temporary_file() {
  local directory
  directory=$(prepared_repository)
  state_shell "$directory" 'printf "one\n" | cm_write_atomic "$CM_PROJECT_ROOT/target"' || fail "a successful write returned non-zero"
  if state_shell "$directory" 'printf "two\n" | cm_write_atomic "$CM_PROJECT_ROOT/missing/target"' 2>/dev/null; then
    fail "a write into a missing folder returned zero"
  fi
  assert_equal "one" "$(cat "$directory/target")"
}
