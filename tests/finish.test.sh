# CLI: finish --status | --done.

test_status_lists_open_checks() {
  local directory
  directory=$(prepared_repository)
  printf '%s\n' "$SIX_PARAMETERS" > "$directory/src/user/alpha.ts"
  run_in "$directory" finish --status
  assert_equal 1 "$STATUS"
  assert_match '^errors [0-9]+: ' "$OUTPUT"
  assert_match '^finish: [0-9]+ open$' "$OUTPUT"
}

test_bare_finish_is_status() {
  local directory status_output
  directory=$(prepared_repository)
  add_clean_module "$directory"
  run_in "$directory" finish --status
  status_output="$OUTPUT"
  run_in "$directory" finish
  assert_equal 1 "$STATUS"
  assert_equal "$status_output" "$OUTPUT"
  assert_contains "$OUTPUT" "coverage not confirmed for the current module files"
}

test_done_confirms_and_status_is_clean() {
  local directory
  directory=$(prepared_repository)
  add_clean_module "$directory"
  run_in "$directory" finish --done
  assert_equal 0 "$STATUS"
  assert_equal "finish: coverage confirmed" "$OUTPUT"
  assert_file "$directory/.git/codemaster/finish-done.json"
  run_in "$directory" finish --status
  assert_equal 0 "$STATUS"
  assert_equal "finish: clean" "$OUTPUT"
}

test_done_refuses_with_open_errors() {
  local directory
  directory=$(prepared_repository)
  printf '%s\n' "$SIX_PARAMETERS" > "$directory/src/user/alpha.ts"
  run_in "$directory" finish --done
  assert_equal 1 "$STATUS"
  assert_match '^errors [0-9]+: ' "$OUTPUT"
  assert_no_file "$directory/.git/codemaster/finish-done.json"
}

test_an_empty_module_set_needs_no_confirmation() {
  local directory
  directory=$(prepared_repository)
  run_in "$directory" finish --status
  assert_equal 0 "$STATUS"
  assert_equal "finish: clean" "$OUTPUT"
}

test_an_unknown_argument_is_a_usage_error() {
  local directory
  directory=$(prepared_repository)
  run_in "$directory" finish --bogus
  assert_equal 2 "$STATUS"
}
