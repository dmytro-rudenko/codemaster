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

test_the_base_manifest_is_read_below_the_top_level() {
  local top project
  top=$(mktemp -d "$TEST_TMP/top.XXXXXX")
  mkdir -p "$top/app"
  cp -R "$REPO_ROOT/tests/fixtures/modular/." "$top/app/"
  project="$top/app"
  printf 'node_modules/\n' > "$project/.gitignore"
  printf '{\n  "name": "modular-fixture",\n  "dependencies": {\n    "old-package": "1.0.0"\n  }\n}\n' > "$project/package.json"
  init_repository "$top"
  printf '{\n  "name": "modular-fixture",\n  "dependencies": {\n    "old-package": "1.0.0",\n    "new-package": "2.0.0"\n  }\n}\n' > "$project/package.json"
  mkdir -p "$project/node_modules/old-package" "$project/node_modules/new-package"
  printf '{"name": "old-package", "version": "1.0.0"}' > "$project/node_modules/old-package/package.json"
  printf '{"name": "new-package", "version": "2.0.0"}' > "$project/node_modules/new-package/package.json"
  run_in "$project" finish --status
  assert_match '^libraries 1 to write or prune$' "$OUTPUT"
}
