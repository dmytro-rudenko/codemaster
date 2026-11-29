# PreToolUse: the commit gate.

denied() {
  assert_equal 0 "$STATUS"
  assert_match '^\{"hookSpecificOutput":\{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"codemaster: git commit is blocked\. Run the codemaster:finish skill \(/codemaster:finish\)\.' "$OUTPUT"
}

clean_and_confirmed() {
  local directory
  directory=$(prepared_repository)
  add_clean_module "$directory"
  run_in "$directory" finish --done
  printf '%s\n' "$directory"
}

test_open_errors_deny_the_commit() {
  local directory
  directory=$(prepared_repository)
  printf '%s\n' "$SIX_PARAMETERS" > "$directory/src/user/alpha.ts"
  gate_hook "$directory" 'git commit -m x'
  denied
  assert_match '^errors [0-9]+: ' "$(hook_field "$OUTPUT" permissionDecisionReason)"
}

test_an_unconfirmed_coverage_denies_the_commit() {
  local directory
  directory=$(prepared_repository)
  add_clean_module "$directory"
  gate_hook "$directory" 'git commit -m x'
  denied
  assert_contains "$(hook_field "$OUTPUT" permissionDecisionReason)" "coverage not confirmed for the current module files"
}

test_an_edit_after_finish_reopens_coverage() {
  local directory
  directory=$(clean_and_confirmed)
  gate_hook "$directory" 'git commit -m x'
  assert_equal "" "$OUTPUT"
  printf 'export function addThree(value: number): number {\n  return value + 3;\n}\n' >> "$directory/src/user/add.ts"
  gate_hook "$directory" 'git commit -m x'
  denied
  assert_contains "$(hook_field "$OUTPUT" permissionDecisionReason)" "coverage not confirmed"
}

test_a_tournament_candidate_denies_the_commit() {
  local directory
  command -v node > /dev/null 2>&1 || skip "node is not installed"
  directory=$(prepared_repository)
  printf 'export function countWords(text) {\n  let total = 0;\n  let inside = false;\n  for (const character of text) {\n    if (character === " ") {\n      inside = false;\n    } else if (!inside) {\n      inside = true;\n      total += 1;\n    }\n  }\n  return total;\n}\n' > "$directory/src/user/count.js"
  mkdir -p "$directory/tests/user"
  printf '// test\n' > "$directory/tests/user/count.test.js"
  gate_hook "$directory" 'git commit -m x'
  denied
  assert_match '^tournament [0-9]+ candidates$' "$(hook_field "$OUTPUT" permissionDecisionReason)"
}

test_libraries_of_a_changed_manifest_deny_and_old_ones_do_not() {
  local directory
  directory=$(copy_fixture modular)
  printf 'node_modules/\n' > "$directory/.gitignore"
  printf '{\n  "name": "modular-fixture",\n  "dependencies": {\n    "old-package": "1.0.0"\n  }\n}\n' > "$directory/package.json"
  init_repository "$directory"
  mkdir -p "$directory/node_modules/old-package" "$directory/node_modules/new-package"
  printf '{"name": "old-package", "version": "1.0.0"}' > "$directory/node_modules/old-package/package.json"
  printf '{"name": "new-package", "version": "2.0.0"}' > "$directory/node_modules/new-package/package.json"
  run_in "$directory" finish --done
  gate_hook "$directory" 'git commit -m x'
  assert_equal "" "$OUTPUT"
  printf '{\n  "name": "modular-fixture",\n  "dependencies": {\n    "old-package": "1.0.0",\n    "new-package": "2.0.0"\n  }\n}\n' > "$directory/package.json"
  gate_hook "$directory" 'git commit -m x'
  denied
  assert_match '^libraries 1 to write or prune$' "$(hook_field "$OUTPUT" permissionDecisionReason)"
}

test_commit_commands_are_recognised() {
  local directory command
  directory=$(prepared_repository)
  printf '%s\n' "$SIX_PARAMETERS" > "$directory/src/user/alpha.ts"
  mkdir -p "$directory/sub"
  for command in 'git commit -m x' 'cd sub && git commit -am x' 'git -C sub commit -m x' 'GIT_AUTHOR_NAME=a git commit -m x' 'git --no-pager commit -m x' 'git status; git commit -m x'; do
    gate_hook "$directory" "$command"
    assert_equal 0 "$STATUS" "$command"
    case "$OUTPUT" in
      *'"permissionDecision":"deny"'*) ;;
      *) fail "no deny for [$command]: $OUTPUT" ;;
    esac
  done
}

test_other_commands_pass() {
  local directory command
  directory=$(prepared_repository)
  printf '%s\n' "$SIX_PARAMETERS" > "$directory/src/user/alpha.ts"
  for command in 'git status' 'echo "git commit"' 'git log --grep commit' 'git commit-tree HEAD^{tree}' 'npm test'; do
    gate_hook "$directory" "$command"
    assert_equal 0 "$STATUS"
    assert_equal "" "$OUTPUT" "$command"
  done
}

test_a_merge_the_switch_and_outside_git_pass() {
  local directory plain
  directory=$(prepared_repository)
  printf '%s\n' "$SIX_PARAMETERS" > "$directory/src/user/alpha.ts"
  git -C "$directory" rev-parse HEAD > "$directory/.git/MERGE_HEAD"
  gate_hook "$directory" 'git commit -m merge'
  assert_equal "" "$OUTPUT"
  rm "$directory/.git/MERGE_HEAD"
  printf '{"libraryDigest": false, "commitGate": false}' > "$directory/.codemaster.json"
  gate_hook "$directory" 'git commit -m x'
  assert_equal 0 "$STATUS"
  assert_equal "" "$OUTPUT"
  plain=$(mktemp -d "$TEST_TMP/plain.XXXXXX")
  gate_hook "$plain" 'git commit -m x'
  assert_equal 0 "$STATUS"
  assert_equal "" "$OUTPUT"
}

test_a_clean_and_confirmed_branch_commits() {
  local directory
  directory=$(clean_and_confirmed)
  gate_hook "$directory" 'git commit -m x'
  assert_equal 0 "$STATUS"
  assert_equal "" "$OUTPUT"
}

test_a_skipped_candidate_and_a_written_library_close_the_gate() {
  local directory
  command -v node > /dev/null 2>&1 || skip "node is not installed"
  directory=$(copy_fixture modular)
  printf 'node_modules/\n' > "$directory/.gitignore"
  init_repository "$directory"
  printf 'export function countWords(text) {\n  let total = 0;\n  let inside = false;\n  for (const character of text) {\n    if (character === " ") {\n      inside = false;\n    } else if (!inside) {\n      inside = true;\n      total += 1;\n    }\n  }\n  return total;\n}\n' > "$directory/src/user/count.js"
  mkdir -p "$directory/tests/user" "$directory/node_modules/new-package" "$directory/.claude/skills/codemaster-libraries"
  printf '// test\n' > "$directory/tests/user/count.test.js"
  printf '{\n  "name": "modular-fixture",\n  "dependencies": {\n    "new-package": "2.0.0"\n  }\n}\n' > "$directory/package.json"
  printf '{"name": "new-package", "version": "2.0.0"}' > "$directory/node_modules/new-package/package.json"
  gate_hook "$directory" 'git commit -m x'
  denied
  run_in "$directory" tournament --skip src/user/count.js#countWords --reason "test"
  printf -- '---\nname: new-package\nversion: 2.0.0\n---\n\n## Purpose\n\nA test package.\n' > "$directory/.claude/skills/codemaster-libraries/new-package.md"
  run_in "$directory" finish --done
  assert_equal 0 "$STATUS"
  gate_hook "$directory" 'git commit -m x'
  assert_equal 0 "$STATUS"
  assert_equal "" "$OUTPUT"
}

test_a_package_removed_from_the_manifest_opens_libraries() {
  local directory
  directory=$(copy_fixture modular)
  printf 'node_modules/\n' > "$directory/.gitignore"
  printf '{\n  "name": "modular-fixture",\n  "dependencies": {\n    "old-package": "1.0.0"\n  }\n}\n' > "$directory/package.json"
  mkdir -p "$directory/.claude/skills/codemaster-libraries" "$directory/node_modules/old-package"
  printf -- '---\nname: old-package\nversion: 1.0.0\n---\n\n## Purpose\n\nAn old package.\n' > "$directory/.claude/skills/codemaster-libraries/old-package.md"
  printf '{"name": "old-package", "version": "1.0.0"}' > "$directory/node_modules/old-package/package.json"
  init_repository "$directory"
  printf '{\n  "name": "modular-fixture"\n}\n' > "$directory/package.json"
  gate_hook "$directory" 'git commit -m x'
  denied
  assert_match '^libraries 1 to write or prune$' "$(hook_field "$OUTPUT" permissionDecisionReason)"
}

test_a_repository_without_commits_does_not_break_the_gate() {
  local directory
  directory=$(copy_fixture modular)
  init_repository "$directory" no-commit
  git -C "$directory" checkout -q --orphan fresh 2>/dev/null
  gate_hook "$directory" 'git commit -m first'
  assert_equal 0 "$STATUS"
  case "$OUTPUT" in
    '' | '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny",'*) ;;
    *) fail "unexpected output: $OUTPUT" ;;
  esac
}

test_errors_alone_deny_the_commit() {
  local directory reason
  directory=$(prepared_repository)
  printf 'export const LIMIT_EXTRA = 1;\n' >> "$directory/src/user/consts.ts"
  gate_hook "$directory" 'git commit -m x'
  denied
  reason=$(hook_field "$OUTPUT" permissionDecisionReason)
  assert_match '^errors [0-9]+: error name-entity-prefix src/user/consts\.ts:' "$reason"
  assert_not_contains "$reason" "coverage not confirmed"
}

test_a_tournament_candidate_alone_denies_the_commit() {
  local directory reason
  command -v node > /dev/null 2>&1 || skip "node is not installed"
  directory=$(prepared_repository)
  mkdir -p "$directory/src/utils" "$directory/tests/utils"
  printf 'export function countWords(text) {\n  let total = 0;\n  let inside = false;\n  for (const character of text) {\n    if (character === " ") {\n      inside = false;\n    } else if (!inside) {\n      inside = true;\n      total += 1;\n    }\n  }\n  return total;\n}\n' > "$directory/src/utils/count.js"
  printf '// test\n' > "$directory/tests/utils/count.test.js"
  gate_hook "$directory" 'git commit -m x'
  denied
  reason=$(hook_field "$OUTPUT" permissionDecisionReason)
  assert_match '^tournament 1 candidates$' "$reason"
  assert_not_contains "$reason" "coverage not confirmed"
  assert_no_match '^errors ' "$reason"
}

test_the_gate_uses_the_commit_directory_below_the_top_level() {
  local top project
  top=$(mktemp -d "$TEST_TMP/top.XXXXXX")
  mkdir -p "$top/app"
  cp -R "$REPO_ROOT/tests/fixtures/modular/." "$top/app/"
  printf '{"libraryDigest": false}' > "$top/app/.codemaster.json"
  init_repository "$top"
  project="$top/app"
  add_clean_module "$project"
  run_in "$project" finish --done
  assert_equal 0 "$STATUS" "finish --done in app/"
  gate_hook "$project" 'git commit -m x'
  assert_equal 0 "$STATUS"
  assert_equal "" "$OUTPUT"
}
