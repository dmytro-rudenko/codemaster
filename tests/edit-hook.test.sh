# PostToolUse: findings of one edited file as additionalContext.

test_an_edited_file_with_a_finding_gives_context() {
  local directory context
  directory=$(prepared_repository)
  printf '%s\n' "$SIX_PARAMETERS" > "$directory/src/user/alpha.ts"
  edit_hook "$directory" "$directory/src/user/alpha.ts"
  assert_equal 0 "$STATUS"
  assert_match '^\{"hookSpecificOutput":\{"hookEventName":"PostToolUse","additionalContext":"codemaster found [0-9]+ errors, [0-9]+ warnings in src/user/alpha\.ts:' "$OUTPUT"
  assert_not_contains "$OUTPUT" '"decision"'
  context=$(hook_field "$OUTPUT" additionalContext)
  assert_match '^error max-params src/user/alpha\.ts:1 ' "$context"
}

test_a_relative_path_gives_the_same_context() {
  local directory absolute
  directory=$(prepared_repository)
  printf '%s\n' "$SIX_PARAMETERS" > "$directory/src/user/alpha.ts"
  edit_hook "$directory" "$directory/src/user/alpha.ts" Write
  absolute="$OUTPUT"
  assert_contains "$absolute" "codemaster found"
  edit_hook "$directory" "src/user/alpha.ts" MultiEdit
  assert_equal "$absolute" "$OUTPUT"
}

test_a_file_name_with_a_space_is_checked() {
  local directory
  directory=$(prepared_repository)
  printf '%s\n' "$SIX_PARAMETERS" > "$directory/src/user/alpha beta.ts"
  edit_hook "$directory" "$directory/src/user/alpha beta.ts"
  assert_contains "$OUTPUT" 'in src/user/alpha beta.ts:'
}

test_quiet_for_clean_code_other_files_excluded_files_and_edit_check_off() {
  local directory
  directory=$(prepared_repository)
  add_clean_module "$directory"
  edit_hook "$directory" "$directory/src/user/add.ts"
  assert_equal "" "$OUTPUT"
  printf '# notes\n' > "$directory/notes.md"
  edit_hook "$directory" "$directory/notes.md"
  assert_equal "" "$OUTPUT"
  printf '%s\n' "$SIX_PARAMETERS" > "$directory/src/user/alpha.ts"
  printf '{"libraryDigest": false, "exclude": ["src/user/alpha.ts"]}' > "$directory/.codemaster.json"
  edit_hook "$directory" "$directory/src/user/alpha.ts"
  assert_equal "" "$OUTPUT"
  printf '{"libraryDigest": false, "editCheck": false}' > "$directory/.codemaster.json"
  edit_hook "$directory" "$directory/src/user/alpha.ts"
  assert_equal 0 "$STATUS"
  assert_equal "" "$OUTPUT"
}

test_many_findings_are_capped_at_ten_lines() {
  local directory number context
  directory=$(prepared_repository)
  : > "$directory/src/user/many.ts"
  for number in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    printf '%s\n' "$SIX_PARAMETERS" | sed "s/sixParameters/sixParameters$number/" >> "$directory/src/user/many.ts"
  done
  mkdir -p "$directory/tests/user"
  printf '// test\n' > "$directory/tests/user/many.test.ts"
  edit_hook "$directory" "$directory/src/user/many.ts"
  context=$(hook_field "$OUTPUT" additionalContext)
  assert_match '^codemaster found 15 errors, 0 warnings in src/user/many\.ts:$' "$context"
  assert_equal 10 "$(printf '%s\n' "$context" | grep -c -E '^(error|warning) ')"
  assert_match '^… and 5 more$' "$context"
}

test_outside_git_the_edit_hook_is_silent() {
  local directory
  directory=$(mktemp -d "$TEST_TMP/plain.XXXXXX")
  printf '%s\n' "$SIX_PARAMETERS" > "$directory/alpha.ts"
  edit_hook "$directory" "$directory/alpha.ts"
  assert_equal 0 "$STATUS"
  assert_equal "" "$OUTPUT"
}

test_findings_of_other_files_are_left_out() {
  local directory
  directory=$(prepared_repository)
  add_clean_module "$directory"
  printf '{\n  "name": "modular-fixture",\n  "dependencies": {\n    "axios": "1.0.0"\n  }\n}\n' > "$directory/package.json"
  edit_hook "$directory" "$directory/src/user/add.ts"
  assert_equal 0 "$STATUS"
  assert_equal "" "$OUTPUT"
}
