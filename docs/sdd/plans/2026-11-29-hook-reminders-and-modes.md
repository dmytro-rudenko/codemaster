# Межа коміту, перевірка після правки і відкриті знахідки — implementation plan

**Goal:** `Stop` запускає лише `check` і пам'ятає відкриті `error`; `PostToolUse` повертає знахідки одного файлу як `additionalContext`; `PreToolUse` відхиляє `git commit`, поки відкриті `errors`, `tournament`, `libraries` або `coverage`; CLI `finish --status | --done`; скіл `/codemaster:finish`; `SessionStart` показує кількість відкритих `error`; версія 0.5.0.
**Spec:** docs/sdd/specs/2026-11-29-hook-reminders-and-modes.md
**Verification:** `bash tests/run.sh` з кореня worktree, останній рядок `<N> passed, 0 failed, <S> skipped`.

dryer: unchecked: bash (dryer не читає bash). kcov: unavailable (build failed).

## Waves
| Wave | Tasks | Why together |
|---|---|---|
| 0 | 0 | alone — acceptance tests, red until the last wave |
| 1 | 1 | alone — стан, проводка CLI і хуків, яку читають усі |
| 2 | 2, 3, 4, 5 | disjoint: `lib/gate.sh` / `lib/finish.sh`+`lib/libraries.sh` / `lib/edit.sh` / `lib/hook.sh` |
| 3 | 6, 7 | disjoint: `lib/gate.sh` (рішення) / скіли, README, маніфести |

Серіалізовано: Task 2 і Task 6 обидва пишуть `lib/gate.sh`, а Task 6 споживає `cm_finish_status` з Task 3 — тому Task 6 у хвилі 3. `cli/codemaster.sh` пишуть Task 1 (проводка) і Task 7 (`CM_VERSION`) — різні хвилі.

## Global constraints
- Bash 3.2 і POSIX awk: без асоціативних масивів, `mapfile`, `${var,,}`, `[[ =~ ]]` з групами; awk без gawk-розширень. Усі виклики awk — через `cm_awk` або `cm_awk_program`.
- Хуки ніколи не ламають сесію: кожен вхід `hook-*` завершується кодом 0; внутрішня помилка — один рядок у stderr; для межі коміту — пропуск коміту (без виводу).
- Стан — лише в `$(cm_state_directory)` (`git rev-parse --git-path codemaster`); запис через `cm_write_atomic` (тимчасовий файл у тій самій теці, потім `mv`).
- `additionalContext` пишеться фактичними реченнями, без наказового способу.
- Правила коду репозиторію: `.codemaster.json` (`layout: off`, `sourceRoot: plugins/codemaster/lib`); функції — `cm_<повні_слова>`, не більше 5 параметрів, вкладеність ≤ 4.
- Кінцевий стан: `bash plugins/codemaster/cli/codemaster.sh check --all` у корені не дає нових `error` у `plugins/codemaster/lib`.
- Environment limits: not found (спека не обробляє великих даних).

## Review Focus
- `git commit` у heredoc або в рядку `bash -c '…git commit…'` — не розпізнається (перше слово сегмента `bash`); очікувано пропускається.
- `file_path` з пробілами в імені — PostToolUse має знайти файл і дати знахідки.
- `open-findings.json` нечитабельний (обрізаний) — `SessionStart` мовчить, `Stop` переписує його.
- Репозиторій без комітів — межа коміту не падає: код 0, а вивід порожній або валідний `deny`.
- Пакет з описом видалено з `package.json` на гілці — `libraries` відкрита через `remove` (видалений цілком `package.json` дає `package.json: missing`, і `remove` не друкується — так працює `cm_library_diff`).

Constraint check: 6 constraints, end state covered by Task 0: `test_the_repository_itself_has_no_new_errors`.

---

### Task 0: acceptance tests

**Writes:** `tests/lib.sh`, `tests/hook.test.sh`, `tests/session.test.sh`, `tests/edit-hook.test.sh`, `tests/gate.test.sh`, `tests/finish.test.sh`, `tests/manifest.test.sh`
**Executor:** claude
**Covers:** усі пункти розділу 6 спеки; кінцевий стан «`check --all` у корені репозиторію не дає нових `error` у `plugins/codemaster/lib`».

- [x] **Step 1: перенести `prepared_repository` і додати хелпери в `tests/lib.sh`.** Видалити `prepared_repository` з `tests/hook.test.sh` (рядки 5–15) і додати в кінець `tests/lib.sh`:

```bash
# prepared_repository [config|none|default]: the modular fixture on branch "work"; default config turns the digest off.
prepared_repository() {
  local directory
  directory=$(copy_fixture modular)
  init_repository "$directory"
  if [ "${1:-default}" = "default" ]; then
    printf '{"libraryDigest": false}' > "$directory/.codemaster.json"
  elif [ "$1" != "none" ]; then
    printf '%s' "$1" > "$directory/.codemaster.json"
  fi
  printf '%s\n' "$directory"
}

# A JSON string literal for any text.
json_string() {
  printf '%s' "$1" | awk 'BEGIN { RS = "\001" } { text = $0 } END { gsub(/\\/, "\\\\", text); gsub(/"/, "\\\"", text); gsub(/\n/, "\\n", text); gsub(/\t/, "\\t", text); printf "\"%s\"", text }'
}

# gate_hook <dir> <command>: the PreToolUse hook on a Bash call; sets STATUS, OUTPUT, ERRORS.
gate_hook() {
  OUTPUT=$(printf '{"cwd": %s, "hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": {"command": %s}}' "$(json_string "$1")" "$(json_string "$2")" | "$CODEMASTER" hook-pre-tool-use 2> "$TEST_TMP/stderr")
  STATUS=$?
  ERRORS=$(cat "$TEST_TMP/stderr")
}

# edit_hook <dir> <file_path> [tool]: the PostToolUse hook after an Edit; sets STATUS, OUTPUT, ERRORS.
edit_hook() {
  OUTPUT=$(printf '{"cwd": %s, "hook_event_name": "PostToolUse", "tool_name": "%s", "tool_input": {"file_path": %s}}' "$(json_string "$1")" "${3:-Edit}" "$(json_string "$2")" | "$CODEMASTER" hook-post-tool-use 2> "$TEST_TMP/stderr")
  STATUS=$?
  ERRORS=$(cat "$TEST_TMP/stderr")
}

# session_hook <dir>: the SessionStart hook; sets STATUS, OUTPUT.
session_hook() {
  OUTPUT=$(printf '{"cwd": %s}' "$(json_string "$1")" | "$CODEMASTER" hook-session-start 2> "$TEST_TMP/stderr")
  STATUS=$?
}

# The value of a string field ("additionalContext", "permissionDecisionReason") with \n and \" unescaped.
hook_field() {
  printf '%s' "$1" | sed -e "s/.*\"$2\":\"//" -e 's/"}}$//' -e 's/\\n/\
/g' -e 's/\\"/"/g'
}

# git_commit_in <dir> <message>: commits everything on the current branch.
git_commit_in() {
  git_in "$1" add -A
  git_in "$1" commit -q -m "$2"
}

# A clean module with a function and its mirror test, for gate and finish tests.
add_clean_module() {
  printf 'export function addTwo(value: number): number {\n  return value + 2;\n}\n' > "$1/src/user/add.ts"
  mkdir -p "$1/tests/user"
  printf "import { addTwo } from '../../src/user/add';\n" > "$1/tests/user/add.test.ts"
}
```

- [x] **Step 2: доповнити `tests/hook.test.sh`** (наявні тести не змінюються, крім видаленого `prepared_repository`):

```bash
test_the_stop_reason_names_finish_and_no_heavy_steps() {
  local directory reason
  directory=$(prepared_repository)
  printf '%s\n' "$SIX_PARAMETERS" >> "$directory/src/user/user.service.ts"
  stop_hook "$directory"
  assert_match '^\{"decision":"block","reason":"Run the codemaster skill \(codemaster:codemaster\) for this branch: fix the findings now\. The tournament, coverage and the library digest run before git commit \(/codemaster:finish\)\.' "$OUTPUT"
  reason=$(hook_reason "$OUTPUT")
  assert_not_contains "$reason" "Tournament candidates"
  assert_not_contains "$reason" "Libraries:"
}

test_with_the_commit_gate_off_the_stop_reason_names_finish_only() {
  local directory
  directory=$(prepared_repository '{"libraryDigest": false, "commitGate": false}')
  printf '%s\n' "$SIX_PARAMETERS" >> "$directory/src/user/user.service.ts"
  stop_hook "$directory"
  assert_contains "$OUTPUT" 'for this branch: fix the findings now. Run /codemaster:finish for the tournament, coverage and the library digest.'
}

test_a_package_json_change_without_findings_is_silent() {
  local directory
  directory=$(prepared_repository)
  printf '{\n  "name": "modular-fixture",\n  "version": "1.0.1"\n}\n' > "$directory/package.json"
  stop_hook "$directory"
  assert_equal 0 "$STATUS"
  assert_equal "" "$OUTPUT"
}

test_the_stop_records_open_findings() {
  local directory state
  directory=$(prepared_repository)
  printf '%s\n' "$SIX_PARAMETERS" >> "$directory/src/user/user.service.ts"
  stop_hook "$directory"
  state="$directory/.git/codemaster/open-findings.json"
  assert_file "$state"
  assert_contains "$(cat "$state")" '"configHash"'
  assert_contains "$(cat "$state")" '"src/user/user.service.ts"'
  assert_match '"errors": [1-9]' "$(cat "$state")"
}

test_an_active_stop_updates_open_findings_without_output() {
  local directory state before after
  directory=$(prepared_repository)
  printf '%s\n%s\n' "$SIX_PARAMETERS" "$(printf '%s' "$SIX_PARAMETERS" | sed 's/sixParameters/otherSix/')" >> "$directory/src/user/user.service.ts"
  stop_hook "$directory"
  state="$directory/.git/codemaster/open-findings.json"
  before=$(grep -o '"errors": [0-9]*' "$state" | grep -o '[0-9]*$')
  grep -v 'otherSix' "$directory/src/user/user.service.ts" > "$TEST_TMP/service.ts"
  cp "$TEST_TMP/service.ts" "$directory/src/user/user.service.ts"
  stop_hook "$directory" true
  assert_equal "" "$OUTPUT"
  after=$(grep -o '"errors": [0-9]*' "$state" | grep -o '[0-9]*$')
  assert_equal "$((before - 1))" "$after"
  assert_contains "$(cat "$state")" "$(git -C "$directory" hash-object --no-filters src/user/user.service.ts)"
}
```

- [x] **Step 3: `tests/session.test.sh`:**

```bash
# SessionStart: the count of open errors.

SIX_PARAMETERS='export function sixParameters(first: number, second: number, third: number, fourth: number, fifth: number, sixth: number) { return first; }'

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

test_an_unreadable_state_file_is_quiet() {
  local directory
  directory=$(two_open_files)
  printf '{"configHash": "x", "files": {' > "$directory/.git/codemaster/open-findings.json"
  session_hook "$directory"
  assert_equal 0 "$STATUS"
  assert_not_contains "$OUTPUT" "open errors"
}
```

- [x] **Step 4: `tests/edit-hook.test.sh`:**

```bash
# PostToolUse: findings of one edited file as additionalContext.

SIX_PARAMETERS='export function sixParameters(first: number, second: number, third: number, fourth: number, fifth: number, sixth: number) { return first; }'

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
  edit_hook "$directory" "$directory/src/user/many.ts"
  context=$(hook_field "$OUTPUT" additionalContext)
  assert_equal 10 "$(printf '%s\n' "$context" | grep -c -E '^(error|warning) ')"
  assert_match '^… and [0-9]+ more$' "$context"
}

test_outside_git_the_edit_hook_is_silent() {
  local directory
  directory=$(mktemp -d "$TEST_TMP/plain.XXXXXX")
  printf '%s\n' "$SIX_PARAMETERS" > "$directory/alpha.ts"
  edit_hook "$directory" "$directory/alpha.ts"
  assert_equal 0 "$STATUS"
  assert_equal "" "$OUTPUT"
}
```

- [x] **Step 5: `tests/gate.test.sh`:**

```bash
# PreToolUse: the commit gate.

SIX_PARAMETERS='export function sixParameters(first: number, second: number, third: number, fourth: number, fifth: number, sixth: number) { return first; }'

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
    assert_contains "$OUTPUT" '"permissionDecision":"deny"' "$command"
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
```

- [x] **Step 6: `tests/finish.test.sh`:**

```bash
# CLI: finish --status | --done.

SIX_PARAMETERS='export function sixParameters(first: number, second: number, third: number, fourth: number, fifth: number, sixth: number) { return first; }'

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
```

- [x] **Step 7: `tests/manifest.test.sh`.** У `test_plugin_manifest` замінити обидва `"0.4.0"` на `"0.5.0"`; у `test_skills_carry_their_names_and_versions` замінити `0\.4\.0` на `0\.5\.0` в обох рядках і додати:

```bash
  assert_match '^name: finish$' "$(frontmatter skills/finish/SKILL.md)"
  assert_match '^version: 0\.5\.0$' "$(frontmatter skills/finish/SKILL.md)"
```

Додати тести:

```bash
test_hooks_cover_four_events() {
  assert_equal '"${CLAUDE_PLUGIN_ROOT}/hooks/pre-tool-use.sh"' "$(json_value hooks/hooks.json hooks/PreToolUse/0/hooks/0/command | sed 's/\\"/"/g')"
  assert_equal "Bash" "$(json_value hooks/hooks.json hooks/PreToolUse/0/matcher)"
  assert_equal '"${CLAUDE_PLUGIN_ROOT}/hooks/post-tool-use.sh"' "$(json_value hooks/hooks.json hooks/PostToolUse/0/hooks/0/command | sed 's/\\"/"/g')"
  assert_equal "Write|Edit|MultiEdit" "$(json_value hooks/hooks.json hooks/PostToolUse/0/matcher)"
  assert_contains "$(cat "$PLUGIN_ROOT/hooks/pre-tool-use.sh")" 'cli/codemaster.sh" hook-pre-tool-use'
  assert_contains "$(cat "$PLUGIN_ROOT/hooks/post-tool-use.sh")" 'cli/codemaster.sh" hook-post-tool-use'
}

test_the_cli_reports_version_0_5_0() {
  assert_equal "codemaster 0.5.0" "$("$CODEMASTER" version)"
}

test_the_repository_itself_has_no_new_errors() {
  local output
  output=$(cd "$REPO_ROOT" && "$CODEMASTER" check --all 2>&1)
  assert_no_match '^error .* plugins/codemaster/lib/' "$output"
}
```

У `test_docs_name_the_bash_cli` додати `skills/finish/SKILL.md` до списку файлів.

- [x] **Step 8: запустити й побачити червоне** — `bash tests/run.sh`, expect рядок `FAIL` для кожного нового тесту, крім `test_the_repository_itself_has_no_new_errors` (може бути зеленим одразу), і останній рядок `<N> passed, <F> failed, <S> skipped` з `F > 0`: поведінки ще немає.

---

### Task 1: стан, проводка CLI і хуків

**Writes:** `plugins/codemaster/lib/state.sh`, `plugins/codemaster/lib/gate.sh`, `plugins/codemaster/lib/finish.sh`, `plugins/codemaster/lib/edit.sh`, `plugins/codemaster/cli/codemaster.sh`, `plugins/codemaster/lib/hook.sh`, `plugins/codemaster/hooks/hooks.json`, `plugins/codemaster/hooks/pre-tool-use.sh`, `plugins/codemaster/hooks/post-tool-use.sh`, `plugins/codemaster/lib/defaults.json`, `tests/state.test.sh`
**Reads:** `plugins/codemaster/lib/common.sh`, `plugins/codemaster/lib/git.sh`, `plugins/codemaster/lib/awk/json.awk`
**Depends on:** Task 0
**Executor:** claude
**Complexity:** complex
**Satisfies:** `test_hooks_cover_four_events` (Task 0)
**Interfaces:**
- Produces: `cm_write_atomic <target>` — читає stdin, пише в `<target>.tmp.$$` у тій самій теці, потім `mv -f`; код 1, якщо запис не вдався (тимчасовий файл видаляється).
- Produces: `cm_config_hash` — друкує `git hash-object --stdin` від вмісту `.codemaster.json`, рядка `--local--` і вмісту `.codemaster.local.json` (відсутній файл — порожньо).
- Produces: `cm_open_findings_read <file>` — друкує `path<TAB>hash<TAB>errors` для кожного запису; порожньо, коли файл відсутній, нечитабельний або `configHash` не збігається з `cm_config_hash`.
- Produces: `cm_open_findings_write <file> <checked paths file> <findings file>` — оновлює стан (3.6 спеки): для кожного шляху з `<checked paths file>` видаляє старий запис і, коли у `<findings file>` (рядки `path<TAB>line<TAB>severity<TAB>rule<TAB>message`, формат `$CM_TMP/findings`) у нього є `error`, пише `{hash, errors}`; інші записи лишаються; `configHash` — поточний. Записи старого файлу з іншим `configHash` відкидаються.
- Produces: вхідні точки `cm_hook_entry hook-pre-tool-use` → `cm_gate_pre_tool_use` і `cm_hook_entry hook-post-tool-use` → `cm_edit_post_tool_use`; CLI `finish` → `cm_finish_command "$@"`. Стаби в `lib/gate.sh`, `lib/edit.sh`, `lib/finish.sh` (порожні функції, що повертають 0; `cm_finish_command` друкує `finish: clean` і повертає 0) — їх замінять Tasks 2–6.
- Produces: `CM_HOOK_INPUT_FLAT` — шлях до сплощеного JSON входу хука (`$CM_TMP/hook.flat`), доступний усім `cm_*_tool_use`.

- [x] **Step 1: unit-тест `tests/state.test.sh`:**

```bash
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
```

- [x] **Step 2: запустити** — `bash tests/run.sh state`, expect `FAIL` обох тестів (`lib/state.sh` немає).
- [x] **Step 3: `lib/state.sh`:**

```bash
# Hook state in <git-path codemaster>: atomic writes, the config hash and open findings.

# cm_write_atomic <target>: stdin into the target through a temporary file in the same folder.
cm_write_atomic() {
  local target="$1" temporary="$1.tmp.$$"
  if cat > "$temporary" && mv -f "$temporary" "$target"; then
    return 0
  fi
  rm -f "$temporary"
  return 1
}

cm_config_hash() {
  {
    [ -f "$CM_PROJECT_ROOT/$CM_CONFIG_FILE" ] && cat "$CM_PROJECT_ROOT/$CM_CONFIG_FILE"
    printf '%s\n' '--local--'
    [ -f "$CM_PROJECT_ROOT/$CM_CONFIG_LOCAL_FILE" ] && cat "$CM_PROJECT_ROOT/$CM_CONFIG_LOCAL_FILE"
  } | git hash-object --stdin 2>/dev/null
}

# cm_open_findings_read <file>: "path<TAB>hash<TAB>errors" of a current state file.
cm_open_findings_read() {
  local file="$1" current
  cm_json_flat "$file" > "$CM_TMP/open.flat" 2>/dev/null || return 0
  [ "$(cm_flat_type "" < "$CM_TMP/open.flat")" = "{" ] || return 0
  current=$(cm_config_hash)
  [ "$(cm_flat_get configHash < "$CM_TMP/open.flat")" = "$current" ] || return 0
  cm_flat_keys files < "$CM_TMP/open.flat" | while IFS= read -r path; do
    [ -n "$path" ] || continue
    printf '%s\t%s\t%s\n' "$path" \
      "$(cm_flat_get "files/$(cm_flat_key "$path")/hash" < "$CM_TMP/open.flat")" \
      "$(cm_flat_get "files/$(cm_flat_key "$path")/errors" < "$CM_TMP/open.flat")"
  done
}
```

`cm_flat_key` — екранування шляху для запиту `flat-get.awk`: подивитися, як `json.awk` кодує `/` у ключах (у `lib/hook.sh` `cm_read_state` декодує `%2F`, `%09`, `%25`), і закодувати так само: `printf '%s' "$1" | sed -e 's/%/%25/g' -e 's#/#%2F#g' -e 's/\t/%09/g'`. Додати `cm_flat_key` у `lib/state.sh`.

`cm_open_findings_write` — один awk над старим станом (`cm_open_findings_read` у файл, тобто лише записи з поточним `configHash`), списком перевірених і знахідками; хеші — `cm_hash_file` для кожного перевіреного файлу з `error`. Вивід — JSON:

```
{
  "configHash": "<hash>",
  "files": {
    "<path>": {"hash": "<hash>", "errors": <N>}
  }
}
```

ключі відсортовано (вставкою, як у `cm_record_checked`), шлях екранується `\\` і `\"`; запис через `cm_write_atomic`.

- [x] **Step 4: проводка.**
  - `cli/codemaster.sh`: після `. "$CM_ROOT/lib/hook.sh"` додати `. "$CM_ROOT/lib/state.sh"`, `. "$CM_ROOT/lib/finish.sh"`, `. "$CM_ROOT/lib/gate.sh"`, `. "$CM_ROOT/lib/edit.sh"`; у `cm_usage` — `<check|conventions|tournament|libraries|finish|install|hook-stop|hook-session-start|hook-pre-tool-use|hook-post-tool-use|version>`; у першому `case` — `finish` поряд із `check`, а `hook-pre-tool-use | hook-post-tool-use` поряд із `hook-stop`; у другому `case` після `libraries)` — `finish) cm_finish_command "$@" ;;`.
  - `lib/hook.sh` `cm_hook_entry`: зберегти `CM_HOOK_INPUT_FLAT="$CM_TMP/hook.flat"`; замінити `if [ "$name" = "hook-session-start" ]; then … else cm_hook_stop; fi` на `case "$name" in hook-session-start) cm_session_start ;; hook-pre-tool-use) cm_gate_pre_tool_use ;; hook-post-tool-use) cm_edit_post_tool_use ;; *) cm_hook_stop ;; esac`.
  - Стаби: `lib/gate.sh` — `cm_gate_pre_tool_use() { return 0; }`; `lib/edit.sh` — `cm_edit_post_tool_use() { return 0; }`; `lib/finish.sh` — `cm_finish_command() { printf 'finish: clean\n'; return 0; }`. Кожен файл починається з рядка-коментаря, що він робить.
  - `hooks/pre-tool-use.sh`: `#!/usr/bin/env bash` і `exec bash "${CLAUDE_PLUGIN_ROOT}/cli/codemaster.sh" hook-pre-tool-use`; `hooks/post-tool-use.sh` — те саме з `hook-post-tool-use`; `chmod +x` обох.
  - `hooks/hooks.json`: додати після `SessionStart`:

```json
    "PreToolUse": [
      { "matcher": "Bash", "hooks": [ { "type": "command", "command": "\"${CLAUDE_PLUGIN_ROOT}/hooks/pre-tool-use.sh\"", "timeout": 300 } ] }
    ],
    "PostToolUse": [
      { "matcher": "Write|Edit|MultiEdit", "hooks": [ { "type": "command", "command": "\"${CLAUDE_PLUGIN_ROOT}/hooks/post-tool-use.sh\"", "timeout": 30 } ] }
    ]
```

  - `lib/defaults.json`: після `"hook": true,` додати `"commitGate": true,` і `"editCheck": true,`.
- [x] **Step 5: запустити** — `bash tests/run.sh state` і `bash tests/run.sh manifest hooks_cover`, expect `ok` для `test_atomic_write_replaces_the_file`, `test_open_findings_round_trip_and_stale_config`, `test_hooks_cover_four_events`; `bash tests/run.sh hook` — усі старі тести `ok`.

---

### Task 2: розпізнавання коміту

**Writes:** `plugins/codemaster/lib/gate.sh`, `tests/commit-detect.test.sh`
**Reads:** `plugins/codemaster/lib/common.sh`
**Depends on:** Task 1
**Executor:** claude
**Complexity:** routine
**Satisfies:** частина `test_commit_commands_are_recognised`, `test_other_commands_pass` (разом із Task 6)
**Interfaces:**
- Produces: `cm_commit_directory <cwd> <command>` — друкує абсолютний каталог коміту й повертає 0, коли команда містить коміт; повертає 1 без виводу інакше. Каталог: `<cwd>`, потім кожен `cd <dir>` попередніх сегментів (відносний — від поточного, абсолютний — як є), потім `-C <dir>` самого сегмента. Перший коміт у команді вирішує.
- Зберігає стаб `cm_gate_pre_tool_use` з Task 1 без змін.

- [ ] **Step 1: unit-тест `tests/commit-detect.test.sh`:**

```bash
# lib/gate.sh: which Bash commands are a git commit, and where.

detect() {
  ( CM_ROOT="$PLUGIN_ROOT" bash -c '. "$CM_ROOT/lib/common.sh"; . "$CM_ROOT/lib/gate.sh"; cm_commit_directory "$1" "$2"' _ "$1" "$2" )
}

test_commits_and_their_directories() {
  assert_equal "/repo" "$(detect /repo 'git commit -m x')"
  assert_equal "/repo/sub" "$(detect /repo 'cd sub && git commit -am x')"
  assert_equal "/other" "$(detect /repo 'cd /other; git commit')"
  assert_equal "/repo/sub" "$(detect /repo 'git -C sub commit -m x')"
  assert_equal "/repo" "$(detect /repo 'GIT_AUTHOR_NAME=a git commit -m x')"
  assert_equal "/repo" "$(detect /repo 'git --no-pager -c user.name=a commit')"
  assert_equal "/repo" "$(detect /repo 'git status | cat
git commit --amend')"
}

test_not_commits() {
  local command
  for command in 'git status' 'echo "git commit"' 'git log --grep commit' 'git commit-tree HEAD^{tree}' 'gitx commit' ''; do
    detect /repo "$command" > /dev/null && fail "detected a commit in [$command]"
  done
  return 0
}
```

- [ ] **Step 2: запустити** — `bash tests/run.sh commit-detect`, expect 2 `FAIL`.
- [ ] **Step 3: реалізувати в `lib/gate.sh`** один awk-прохід (`cm_awk`) з `-v cwd=`: розбити на сегменти по `&&`, `||`, `;`, `|`, `\n` поза лапками (`'` і `"`); у сегменті розбити на слова з урахуванням лапок; пропустити слова виду `^[A-Za-z_][A-Za-z0-9_]*=`; якщо перше слово `cd` — оновити каталог (`..` не нормалізується, лише склеювання `dir/sub`); якщо перше слово `git` — пропускати опції: `-C` (наступне слово — каталог, застосувати), `-c` (пропустити наступне), слова на `-`; наступне слово рівно `commit` → надрукувати каталог і вийти з 0. Кінець без коміту — вихід 1.
- [ ] **Step 4: запустити** — `bash tests/run.sh commit-detect`, expect `ok` обох.

---

### Task 3: `finish --status | --done`

**Writes:** `plugins/codemaster/lib/finish.sh`, `plugins/codemaster/lib/libraries.sh`
**Reads:** `plugins/codemaster/lib/check.sh`, `plugins/codemaster/lib/tournament.sh`, `plugins/codemaster/lib/git.sh`, `plugins/codemaster/lib/state.sh`
**Depends on:** Task 1
**Executor:** claude
**Complexity:** complex
**Satisfies:** усі тести `tests/finish.test.sh`; перевірки `tournament`, `libraries`, `coverage` для `tests/gate.test.sh` (разом із Task 6)

Уточнення спеки 3.3 (`libraries`): «пакети, оголошені у змінених `package.json`» читаються як пакети, **додані або змінені** в такому маніфесті відносно бази гілки (пара «ім'я → версія» є зараз і її немає в базі). Інакше старі пакети маніфесту, у якому змінено одне поле, блокували б коміт — саме те, чого рішення 3.3 мало уникнути. Тест `test_libraries_of_a_changed_manifest_deny_and_old_ones_do_not` фіксує це прочитання.
**Interfaces:**
- Consumes: `cm_write_atomic`, `cm_state_directory` (Task 1, `lib/git.sh`).
- Produces: `cm_finish_status` — друкує рядки статусу для відкритих перевірок у порядку `errors`, `tournament`, `libraries`, `coverage`:
  - `errors <N>: <перший рядок error>` і ще до 9 рядків `error …` (формат `check`), по одному на рядок;
  - `tournament <N> candidates`;
  - `libraries <N> to write or prune`;
  - `coverage not confirmed for the current module files`.

  Повертає 0, коли нічого не відкрито, 1 — інакше. Встановлює `CM_FINISH_COVERAGE_HASH`. Потребує `cm_ensure_ast_grep`; коли ast-grep недоступний — повертає 2.
- Produces: `cm_finish_command [--status|--done]` — замінює стаб Task 1; без аргументів = `--status`; невідомий аргумент — `cm_stderr "usage: codemaster finish [--status|--done]"`, код 2.
- Produces: `cm_library_diff [per_run]` — необов'язковий ліміт; без аргументу поводиться як зараз (`libraryDigestPerRun`).

- [ ] **Step 1: побачити червоне** — `bash tests/run.sh finish`, expect `FAIL` для всіх тестів, крім `test_an_empty_module_set_needs_no_confirmation` і, можливо, `test_bare_finish_is_status` (стаб друкує `finish: clean`).
- [ ] **Step 2: `cm_library_diff`** у `lib/libraries.sh`: перший рядок функції — `per_run=${1:-$(cm_cfg libraryDigestPerRun)}` замість `per_run=$(cm_cfg libraryDigestPerRun)`. Нічого іншого не змінювати.
- [ ] **Step 3: `lib/finish.sh`:**

```bash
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
    if [ -n "$base" ] && cm_git show "$base:$manifest" > "$CM_TMP/finish.base.json"; then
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
```

`cm_finish_status`: `cm_ensure_ast_grep 2>/dev/null || return 2`; `cm_changed_paths | cm_select_sources > "$CM_TMP/finish.files"`; `cm_changed_paths | cm_select_styles > "$CM_TMP/finish.styles"`; `cm_run_checks "$CM_TMP/finish.files" "$CM_TMP/finish.styles"`; error-рядки — `cm_report text | grep '^error '`; кандидати — `cm_find_candidates "$CM_TMP/finish.files" 2>/dev/null | grep -c .`; бібліотеки — `cm_finish_library_count`; покриття — `CM_FINISH_COVERAGE_HASH=$(cm_finish_coverage_hash)`, закрито, коли `$CM_FINISH_COVERAGE_HASH` дорівнює `$(printf '' | git hash-object --stdin)` або значенню `coverageHash` у `$(cm_state_directory)/finish-done.json` (`cm_json_flat` + `cm_flat_get coverageHash`). Перевірити, яку колонку `$CM_TMP/parsed.roles` займає кількість функцій (у `cm_run_checks` це шоста, `functions`, `-` коли невідомо) і чи `cm_run_checks` її заповнює для файлів без функцій.

`cm_finish_command`:
- `--status` (або без аргументів): `cm_finish_status > "$CM_TMP/finish.out"`; код 2 → `cm_stderr "codemaster: ast-grep is not available"`, повернути 1; друкувати `finish.out`; останній рядок `finish: clean` (код 0) або `finish: <K> open` (код 1), де `K` — кількість відкритих перевірок (рядки, що починаються з `errors `, `tournament `, `libraries `, `coverage `).
- `--done`: `cm_finish_status`; відкриті `errors`/`tournament`/`libraries` → друкувати лише їхні рядки, код 1; інакше `printf '{"coverageHash": "%s"}\n' "$CM_FINISH_COVERAGE_HASH" | cm_write_atomic "$(cm_state_directory)/$CM_FINISH_FILE"`, друкувати `finish: coverage confirmed`, код 0.
- Поза git: друкувати `codemaster: not a git repository`, код 2.

- [ ] **Step 4: запустити** — `bash tests/run.sh finish`, expect `ok` для всіх шести; `bash tests/run.sh libraries`, expect усі `ok` (старі тести дайджесту не змінились).

---

### Task 4: перевірка файлу після правки

**Writes:** `plugins/codemaster/lib/edit.sh`
**Reads:** `plugins/codemaster/lib/check.sh`, `plugins/codemaster/lib/files.sh`, `plugins/codemaster/lib/astgrep.sh`, `plugins/codemaster/lib/hook.sh`
**Depends on:** Task 1
**Executor:** claude
**Complexity:** routine
**Satisfies:** усі тести `tests/edit-hook.test.sh`
**Interfaces:**
- Consumes: `CM_HOOK_INPUT_FLAT`, `CM_PROJECT_ROOT`, `CM_CFG_HOOK` (Task 1, `cm_hook_entry`).
- Produces: `cm_edit_post_tool_use` — замінює стаб; друкує один JSON-об'єкт або нічого; завжди повертає 0.

- [ ] **Step 1: побачити червоне** — `bash tests/run.sh edit-hook`, expect `FAIL` для `test_an_edited_file_with_a_finding_gives_context`, `test_a_relative_path_gives_the_same_context`, `test_a_file_name_with_a_space_is_checked`, `test_many_findings_are_capped_at_ten_lines`.
- [ ] **Step 2: реалізувати** `cm_edit_post_tool_use` у `lib/edit.sh`:
  1. `[ "$CM_CFG_HOOK" = "true" ] || return 0`; `[ "$(cm_cfg editCheck)" = "true" ] || return 0`; `cm_is_repository || return 0`.
  2. `path=$(cm_flat_get tool_input/file_path < "$CM_HOOK_INPUT_FLAT")`; порожньо → 0. Абсолютний (`/…` або `X:…`) — відрізати префікс `$CM_PROJECT_ROOT/` (також `$(cd "$CM_PROJECT_ROOT" && pwd -P)/`), інакше — повернути 0 (поза проєктом). Відносний — як є, без `./`.
  3. `printf '%s\n' "$path" | cm_select_sources | cm_exclude_filter > "$CM_TMP/edit.files"`; порожньо → 0.
  4. ast-grep: `[ -x "$(cm_installed_binary)" ] || cm_has_command ast-grep || return 0` — перевірити в `lib/astgrep.sh`, яка функція знаходить бінарник без завантаження (`cm_ensure_ast_grep` завантажує — її не викликати; якщо є функція пошуку без завантаження, використати її).
  5. `cm_run_checks "$CM_TMP/edit.files" ""`; рядки знахідок — `cm_report text | grep -E '^(error|warning) '` у `$CM_TMP/edit.lines`; порожньо → 0.
  6. Текст: `codemaster found <E> errors, <W> warnings in <path>:`, далі `head -n 10`, далі `… and <N> more` при більше ніж 10; через `cm_single_line` для кожного рядка; JSON — `printf '{"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":%s}}\n' "$(cm_json_quote "$text")"`.
- [ ] **Step 3: запустити** — `bash tests/run.sh edit-hook`, expect усі 6 `ok`.

---

### Task 5: `Stop` лише з `check`, відкриті знахідки, `SessionStart`

**Writes:** `plugins/codemaster/lib/hook.sh`
**Reads:** `plugins/codemaster/lib/state.sh`, `plugins/codemaster/lib/check.sh`
**Depends on:** Task 1
**Executor:** claude
**Complexity:** complex
**Satisfies:** нові тести `tests/hook.test.sh` (`test_the_stop_reason_names_finish_and_no_heavy_steps`, `test_with_the_commit_gate_off_the_stop_reason_names_finish_only`, `test_a_package_json_change_without_findings_is_silent`, `test_the_stop_records_open_findings`, `test_an_active_stop_updates_open_findings_without_output`), усі тести `tests/session.test.sh`
**Interfaces:**
- Consumes: `cm_open_findings_write`, `cm_open_findings_read`, `cm_write_atomic` (Task 1).
- Produces: `CM_HOOK_OPEN_FILE="open-findings.json"`.

- [ ] **Step 1: побачити червоне** — `bash tests/run.sh hook` і `bash tests/run.sh session`, expect `FAIL` перелічених тестів; старі тести `ok`.
- [ ] **Step 2: `cm_hook_stop`.**
  - `CM_HOOK_HEADER` стає функцією `cm_hook_header`: коли `commitGate` — `true`, `Run the codemaster skill (codemaster:codemaster) for this branch: fix the findings now. The tournament, coverage and the library digest run before git commit (/codemaster:finish).`; інакше — `Run the codemaster skill (codemaster:codemaster) for this branch: fix the findings now. Run /codemaster:finish for the tournament, coverage and the library digest.`
  - Гілка `stop_hook_active = true`: після `cm_read_deferred` і складання `$CM_TMP/hook.checked` — `cm_ensure_ast_grep 2>/dev/null` і, коли вдалося, `cm_run_checks "$CM_TMP/hook.checked" "$CM_TMP/hook.pending.styles"` та `cm_open_findings_write "$state/$CM_HOOK_OPEN_FILE" "$CM_TMP/hook.checked" "$CM_TMP/findings"`; потім `cm_record_checked` і `return 0` як зараз; нічого не друкувати.
  - Основна гілка: видалити `cm_find_candidates …`, блок `libraryDigest`/`cm_library_summary`, `CM_LIBRARIES_BLOCKING` і обидва `cm_capped "Tournament candidates …"` та `Libraries:` з `reason`. Після `cm_run_checks` — `cm_open_findings_write "$state/$CM_HOOK_OPEN_FILE" "$CM_TMP/hook.files" "$CM_TMP/findings"`. Умова мовчання: `[ -z "$profile" ] && [ ! -s "$CM_TMP/hook.findings" ]`.
  - `cm_record_checked`: замінити `cat "$CM_TMP/state.json" > "$CM_HOOK_STATE"` на `cm_write_atomic "$CM_HOOK_STATE" < "$CM_TMP/state.json"`; `cm_write_path_list` — писати у `$CM_TMP/deferred.json`, потім `cm_write_atomic "$state/$CM_HOOK_DEFERRED_FILE" < "$CM_TMP/deferred.json"`.
- [ ] **Step 3: `cm_session_start`:** після наявних рядків — коли `cm_is_repository` і `state=$(cm_state_directory)`: `cm_open_findings_read "$state/$CM_HOOK_OPEN_FILE"` → для кожного рядка порівняти хеш з `cm_hash_file "$CM_PROJECT_ROOT/$path"`; сума `errors` і кількість файлів з поточним хешем; коли сума > 0 — `printf 'codemaster: %d open errors in %d files on this branch; git commit is blocked until they are fixed.\n'`. Коли `commitGate` — `false`, друге речення — `run /codemaster:finish before committing.` *(рішення виконавця: текст спеки фіксує лише варіант з межею).* Нічого не перевіряти наново.
- [ ] **Step 4: запустити** — `bash tests/run.sh hook` і `bash tests/run.sh session`, expect усі `ok`.

---

### Task 6: рішення межі коміту

**Writes:** `plugins/codemaster/lib/gate.sh`
**Reads:** `plugins/codemaster/lib/finish.sh`, `plugins/codemaster/lib/git.sh`
**Depends on:** Task 2, Task 3
**Executor:** claude
**Complexity:** complex
**Satisfies:** усі тести `tests/gate.test.sh`
**Interfaces:**
- Consumes: `cm_commit_directory` (Task 2), `cm_finish_status` (Task 3), `CM_HOOK_INPUT_FLAT` (Task 1).
- Produces: `cm_gate_pre_tool_use` — замінює стаб; друкує JSON `deny` або нічого; завжди повертає 0.

- [ ] **Step 1: побачити червоне** — `bash tests/run.sh gate`, expect `FAIL` для тестів з `denied`.
- [ ] **Step 2: реалізувати** у `lib/gate.sh` (функцію `cm_commit_directory` не змінювати):
  1. `[ "$(cm_flat_get tool_name < "$CM_HOOK_INPUT_FLAT")" = "Bash" ] || return 0`.
  2. `directory=$(cm_commit_directory "$CM_PROJECT_ROOT" "$(cm_flat_get tool_input/command < "$CM_HOOK_INPUT_FLAT")") || return 0`; `[ -d "$directory" ] || return 0`.
  3. `CM_PROJECT_ROOT=$(cd "$directory" && git rev-parse --show-toplevel 2>/dev/null) || return 0`; порожньо → 0; `cm_config_load "$CM_PROJECT_ROOT"`; скинути `CM_DIFF_BASE_DONE=` і `CM_LAYOUT=`.
  4. `[ "$CM_CFG_HOOK" = "true" ] && [ "$(cm_cfg commitGate)" = "true" ] || return 0`.
  5. Для кожного з `MERGE_HEAD rebase-merge rebase-apply CHERRY_PICK_HEAD REVERT_HEAD`: `[ -e "$(cm_git rev-parse --git-path "$name")" ]` (відносний шлях — від `$CM_PROJECT_ROOT`) → `return 0`.
  6. `cm_finish_status > "$CM_TMP/gate.out" 2>/dev/null`; код 0 або 2 → `return 0`.
  7. `printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":%s}}\n' "$(cm_json_quote "$(printf 'codemaster: git commit is blocked. Run the codemaster:finish skill (/codemaster:finish).\n'; cm_single_line < "$CM_TMP/gate.out")")"`.
  8. Будь-яка невдала команда раніше — `return 0` без виводу (ніяких `set -e`).
- [ ] **Step 3: запустити** — `bash tests/run.sh gate` і `bash tests/run.sh commit-detect`, expect усі `ok`.

---

### Task 7: скіли, документація, версія 0.5.0

**Writes:** `plugins/codemaster/skills/codemaster/SKILL.md`, `plugins/codemaster/skills/codemaster-audit/SKILL.md`, `plugins/codemaster/skills/finish/SKILL.md`, `plugins/codemaster/skills/codemaster/references/rules.md`, `README.md`, `plugins/codemaster/.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`, `plugins/codemaster/cli/codemaster.sh`
**Reads:** `docs/sdd/specs/2026-11-29-hook-reminders-and-modes.md`
**Depends on:** Task 1
**Executor:** claude
**Complexity:** routine
**Satisfies:** `test_plugin_manifest`, `test_skills_carry_their_names_and_versions`, `test_the_cli_reports_version_0_5_0`, `test_docs_name_the_bash_cli`
**Interfaces:**
- Consumes: CLI `finish --status | --done` (Task 3), поля `commitGate`, `editCheck` (Task 1).

- [ ] **Step 1: побачити червоне** — `bash tests/run.sh manifest`, expect `FAIL` для чотирьох перелічених тестів.
- [ ] **Step 2: `skills/finish/SKILL.md`:**

```markdown
---
name: finish
version: '0.5.0'
description: Use before git commit, when the codemaster commit gate denies a commit, or when the user runs /codemaster:finish. Runs the function tournament, the library digest and coverage for the branch, then confirms coverage with finish --done.
---

# codemaster finish

The commit gate denies `git commit` while `finish --status` lists open checks. Every command is `bash "${CLAUDE_PLUGIN_ROOT}/cli/codemaster.sh" <subcommand>`, run from the project root.

1. Run `finish --status`. Each line names an open check: `errors`, `tournament`, `libraries`, `coverage`.
2. `errors`: fix them as steps 1 and 2 of the `codemaster` skill say (`codemaster:codemaster`), including the `rules.<id>` + `reason` escape for a finding that contradicts a project rule.
3. Tournament — <перенести дослівно крок 3 з нинішнього `skills/codemaster/SKILL.md`, з підпунктами 1–5 і двома пунктами про `--skip` та `--candidates`>.
4. Libraries — <перенести дослівно крок 4>.
5. Coverage — <перенести дослівно крок 5 з підпунктами 1–3 і абзацом про рядок, який чесно не покрити>.
6. Run `finish --done`. It records the coverage confirmation for the current module files; any later edit to them reopens `coverage`.
7. Report: coverage of the changed modules, tournament winners and skipped functions, libraries added or removed, and every `rules.<id>` you wrote with its reason.
```

- [ ] **Step 3: `skills/codemaster/SKILL.md`:** `version: '0.5.0'`; у «After the Stop hook» — перший абзац: `The hook blocks with a report that starts with \`Run the codemaster skill (codemaster:codemaster) for this branch: fix the findings now.\``; лишити кроки 1, 2, 6, 7 (перенумерувати 1–4; у звіті прибрати турнір, бібліотеки, покриття); видалити кроки 3, 4, 5; додати розділ:

```markdown
## Before git commit

The tournament, the library digest and coverage run in the `finish` skill (`codemaster:finish`, `/codemaster:finish`). The commit gate denies `git commit` until `finish --status` is clean; run the `finish` skill then.
```

  `skills/codemaster-audit/SKILL.md`: `version: '0.5.0'`; у кроці 3 «with the command order of step 5 of the `codemaster` skill» → «with the command order of step 5 of the `finish` skill».
- [ ] **Step 4: `references/rules.md`:** у таблицю `.codemaster.json` після рядка `hook` додати `| \`commitGate\` | boolean | \`true\` |` і `| \`editCheck\` | boolean | \`true\` |`.
- [ ] **Step 5: `README.md`:** у переліку хуків замінити опис `Stop` (рядок 26) на: Stop runs `check` on the changed files, blocks once per file state, and records open errors; додати пункти `PostToolUse` (after Write, Edit or MultiEdit: the findings of that file as context, never blocks) і `PreToolUse` (the commit gate: denies `git commit` while errors, tournament candidates, library summaries of changed manifests or the coverage confirmation are open; skipped during a merge or rebase; `commitGate: false` turns it off); у `SessionStart` додати рядок про відкриті `error`; у таблицю команд — `| \`finish --status\` | lists what is open before a commit |`, `| \`finish --done\` | confirms coverage for the current module files |`, `| \`hook-pre-tool-use\`, \`hook-post-tool-use\` | the gate and edit hook entry points |` (до рядка `hook-stop`); у розділ скілів — `- \`codemaster:finish\` (\`/codemaster:finish\`) runs the tournament, the library digest and coverage before a commit.`; у перше речення README — «After each answer a \`Stop\` hook runs deterministic checks … ; before \`git commit\` a gate asks for the tournament, the library digest and coverage.» замість згадки, що Stop шукає кандидатів і бібліотеки.
- [ ] **Step 6: версія і опис:** `plugins/codemaster/.claude-plugin/plugin.json` `"version": "0.5.0"`; `.claude-plugin/marketplace.json` `plugins/0/version` → `"0.5.0"`; `description` в обох: `Code-organisation rules for TypeScript, JavaScript, Python, Go, Rust, Java, Kotlin, C#, PHP, Ruby, C and C++: a Stop hook and an edit hook run deterministic checks (layout, names, parameters, nesting), a commit gate asks for a three-variant function tournament, a library digest and coverage, and the codemaster skills fix what they find while following the project's own conventions first. Written in bash: it needs only bash, git and the standard POSIX tools, and fetches ast-grep by itself on first use.`; `cli/codemaster.sh` `CM_VERSION="0.5.0"`.
- [ ] **Step 7: запустити** — `bash tests/run.sh manifest`, expect усі `ok`.

---

## Finish

`bash tests/run.sh` — останній рядок `<N> passed, 0 failed, <S> skipped`. Останнім — `test_the_repository_itself_has_no_new_errors` (`bash tests/run.sh manifest no_new_errors`), expect `ok`.
