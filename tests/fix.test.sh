# check --fix: destructuring and file-name-suffix renames.

# fix_project <config>: an empty git project on branch "work" with the given .codemaster.json.
fix_project() {
  local directory
  local config='{"layout": "modular"}'
  [ -n "${1:-}" ] && config="$1"
  directory=$(mktemp -d "$TEST_TMP/fix.XXXXXX")
  printf '%s' "$config" > "$directory/.codemaster.json"
  init_repository "$directory"
  printf '%s\n' "$directory"
}

put() {
  mkdir -p "$(dirname "$1")"
  printf '%b' "$2" > "$1"
}

commit_all() {
  git_in "$1" add -A
  git_in "$1" commit -q -m files
}

test_destructuring_keeps_semicolons_and_skips_let() {
  local directory extension
  for extension in ts tsx js; do
    directory=$(fix_project '{"layout": "off"}')
    put "$directory/src/read.$extension" 'const name = user.name;\nconst id = user["id"]\nlet age = user.age;\n'
    run_in "$directory" check --fix "src/read.$extension"
    assert_equal 'const { name } = user;
const { id } = user
let age = user.age;' "$(cat "$directory/src/read.$extension")"
    assert_match "^fixed prefer-destructuring src/read\\.$extension:1\$" "$OUTPUT"
    assert_match "^fixed prefer-destructuring src/read\\.$extension:2\$" "$OUTPUT"
    assert_match '^fix: 2 fixed, 0 renamed, 0 skipped$' "$OUTPUT"
  done
}

test_a_rule_turned_off_is_not_fixed() {
  local directory
  directory=$(fix_project '{"layout": "off", "rules": {"prefer-destructuring": "off"}}')
  put "$directory/src/read.ts" 'const name = user.name;\n'
  run_in "$directory" check --fix src/read.ts
  assert_equal 'const name = user.name;' "$(cat "$directory/src/read.ts")"
  assert_match '^fix: 0 fixed, 0 renamed, 0 skipped$' "$OUTPUT"
}

test_a_rename_rewrites_every_literal_reference() {
  local directory
  directory=$(fix_project)
  put "$directory/src/user/user.consts.ts" 'export const USER_LIMIT = 1;\n'
  put "$directory/src/user/user.service.ts" "import { USER_LIMIT } from './user.consts';\nexport function readLimit(): number { return USER_LIMIT; }\n"
  put "$directory/src/user/load.js" "const values = require('./user.consts');\nmodule.exports = values;\n"
  put "$directory/src/admin/admin.service.ts" "export async function loadAdmin() { return import('../user/user.consts.js'); }\n"
  put "$directory/src/user/index.ts" "export * from './user.consts';\n"
  commit_all "$directory"
  run_in "$directory" check --fix --all
  assert_match '^renamed src/user/user\.consts\.ts -> src/user/consts\.ts \(4 imports rewritten\)$' "$OUTPUT"
  assert_no_file "$directory/src/user/user.consts.ts"
  assert_file "$directory/src/user/consts.ts"
  assert_contains "$(cat "$directory/src/user/user.service.ts")" "from './consts';"
  assert_contains "$(cat "$directory/src/user/load.js")" "require('./consts')"
  assert_contains "$(cat "$directory/src/admin/admin.service.ts")" "import('../user/consts.js')"
  assert_contains "$(cat "$directory/src/user/index.ts")" "export * from './consts';"
  assert_match '^R  src/user/user\.consts\.ts -> src/user/consts\.ts$' "$(git -C "$directory" status --porcelain)"
}

test_a_similar_name_is_neither_blocking_nor_rewritten() {
  local directory
  directory=$(fix_project)
  put "$directory/src/user/user.consts.ts" 'export const USER_LIMIT = 1;\n'
  put "$directory/src/admin/admin-user.consts.ts" 'export const ADMIN_LIMIT = 2;\n'
  put "$directory/src/admin/admin.service.ts" "import { ADMIN_LIMIT } from './admin-user.consts';\nimport { USER_LIMIT } from '../user/user.consts';\nexport function readLimits(): number { return ADMIN_LIMIT + USER_LIMIT; }\n"
  commit_all "$directory"
  run_in "$directory" check --fix src/user/user.consts.ts
  assert_match '^renamed src/user/user\.consts\.ts -> src/user/consts\.ts \(1 imports rewritten\)$' "$OUTPUT"
  assert_no_file "$directory/src/user/user.consts.ts"
  assert_contains "$(cat "$directory/src/admin/admin.service.ts")" "from './admin-user.consts';"
  assert_contains "$(cat "$directory/src/admin/admin.service.ts")" "from '../user/consts';"
}

test_scss_references_and_partials_are_rewritten() {
  local directory
  directory=$(fix_project)
  put "$directory/src/card/card.module.scss" '.card { color: red; }\n'
  put "$directory/src/card/theme.scss" '@use "./card.module";\n'
  put "$directory/src/panel/_panel.module.scss" '.panel { color: blue; }\n'
  put "$directory/src/panel/theme.scss" "@use './panel.module';\n"
  commit_all "$directory"
  run_in "$directory" check --fix --all
  assert_file "$directory/src/card/card.scss"
  assert_no_file "$directory/src/card/card.module.scss"
  assert_no_file "$directory/src/panel/_panel.module.scss"
  assert_contains "$(cat "$directory/src/card/theme.scss")" '@use "./card";'
  assert_file "$directory/src/panel/_panel.scss"
  assert_contains "$(cat "$directory/src/panel/theme.scss")" "@use './panel';"
}

test_a_css_module_imported_from_code_is_skipped() {
  local directory
  directory=$(fix_project)
  put "$directory/src/card/card.module.scss" '.card { color: red; }\n'
  put "$directory/src/card/card.tsx" "import styles from './card.module.scss';\nexport function Card() { return styles.card; }\n"
  commit_all "$directory"
  run_in "$directory" check --fix --all
  assert_match '^skipped src/card/card\.module\.scss: imported as a CSS module in src/card/card\.tsx:1$' "$OUTPUT"
  assert_file "$directory/src/card/card.module.scss"
}

test_unproved_references_block_the_rename() {
  local directory
  directory=$(fix_project)
  put "$directory/src/user/user.consts.ts" 'export const USER_LIMIT = 1;\n'
  put "$directory/src/app.ts" "import { USER_LIMIT } from '@/user/user.consts';\nexport function readLimit(): number { return USER_LIMIT; }\n"
  commit_all "$directory"
  run_in "$directory" check --fix --all
  assert_match '^skipped src/user/user\.consts\.ts: referenced in src/app\.ts:1$' "$OUTPUT"
  assert_file "$directory/src/user/user.consts.ts"
  assert_contains "$(cat "$directory/src/app.ts")" "'@/user/user.consts'"
}

test_a_reference_in_markdown_blocks_the_rename() {
  local directory
  directory=$(fix_project)
  put "$directory/src/user/user.consts.ts" 'export const USER_LIMIT = 1;\n'
  put "$directory/README.md" "Use it:\n\n    import { USER_LIMIT } from './user.consts';\n"
  commit_all "$directory"
  run_in "$directory" check --fix --all
  assert_match '^skipped src/user/user\.consts\.ts: referenced in README\.md:3$' "$OUTPUT"
}

test_an_existing_target_and_other_languages_are_skipped() {
  local directory
  directory=$(fix_project)
  put "$directory/src/user/user.consts.ts" 'export const USER_LIMIT = 1;\n'
  put "$directory/src/user/consts.ts" 'export const OTHER_LIMIT = 2;\n'
  put "$directory/src/billing/billing.consts.py" 'BILLING_LIMIT = 1\n'
  commit_all "$directory"
  run_in "$directory" check --fix --all
  assert_match '^skipped src/user/user\.consts\.ts: target src/user/consts\.ts exists$' "$OUTPUT"
  assert_match '^skipped src/billing/billing\.consts\.py: references are not checked for python$' "$OUTPUT"
}

test_outside_git_renames_are_skipped() {
  local directory
  directory=$(mktemp -d "$TEST_TMP/plain.XXXXXX")
  printf '{"layout": "modular"}' > "$directory/.codemaster.json"
  put "$directory/src/user/user.consts.ts" 'export const USER_LIMIT = 1;\n'
  run_in "$directory" check --fix src
  assert_match '^skipped src/user/user\.consts\.ts: references are not checked outside git$' "$OUTPUT"
}

test_a_second_run_changes_nothing() {
  local directory
  directory=$(fix_project)
  put "$directory/src/user/user.consts.ts" 'export const USER_LIMIT = 1;\n'
  put "$directory/src/user/user.service.ts" "import { USER_LIMIT } from './user.consts';\nexport function readLimit(): number { const limit = config.limit; return USER_LIMIT + limit; }\n"
  commit_all "$directory"
  run_in "$directory" check --fix --all
  assert_match '^fix: 1 fixed, 1 renamed, 0 skipped$' "$OUTPUT"
  run_in "$directory" check --fix --all
  assert_match '^fix: 0 fixed, 0 renamed, 0 skipped$' "$OUTPUT"
}

test_an_interrupted_rename_is_finished() {
  local directory
  directory=$(fix_project)
  put "$directory/src/user/user.consts.ts" 'export const USER_LIMIT = 1;\n'
  put "$directory/src/user/user.service.ts" "import { USER_LIMIT } from './consts';\nexport function readLimit(): number { return USER_LIMIT; }\n"
  commit_all "$directory"
  run_in "$directory" check --fix --all
  assert_match '^renamed src/user/user\.consts\.ts -> src/user/consts\.ts \(0 imports rewritten\)$' "$OUTPUT"
  assert_file "$directory/src/user/consts.ts"
  assert_no_file "$directory/src/user/user.consts.ts"
}

test_the_exit_status_follows_check() {
  local directory
  directory=$(fix_project '{"layout": "off"}')
  put "$directory/src/read.ts" 'const name = user.name;\n'
  run_in "$directory" check --fix src/read.ts
  assert_equal 0 "$STATUS"
  assert_match '^fix: 1 fixed, 0 renamed, 0 skipped$' "$OUTPUT"
  put "$directory/src/wide.ts" 'export function wide(first: number, second: number, third: number, fourth: number, fifth: number, sixth: number) { return first; }\n'
  run_in "$directory" check --fix src/wide.ts
  assert_equal 1 "$STATUS"
}

test_json_carries_the_fixes() {
  local directory
  directory=$(fix_project)
  put "$directory/src/user/user.consts.ts" 'export const USER_LIMIT = 1;\n'
  put "$directory/src/user/user.service.ts" "import { USER_LIMIT } from './user.consts';\nexport function readLimit(): number { const limit = config.limit; return USER_LIMIT + limit; }\n"
  commit_all "$directory"
  run_in "$directory" check --fix --json --all
  assert_contains "$OUTPUT" '"fixes":{"fixed":[{"file":"src/user/user.service.ts","line":2}],"renamed":[{"from":"src/user/user.consts.ts","to":"src/user/consts.ts","imports":1}],"skipped":[]}'
  assert_no_match '^fixed ' "$OUTPUT"
  run_in "$directory" check --json --all
  assert_not_contains "$OUTPUT" '"fixes"'
}

test_no_changed_files_report_zero_fixes() {
  local directory
  directory=$(fix_project)
  run_in "$directory" check --fix
  assert_match '^fix: 0 fixed, 0 renamed, 0 skipped$' "$OUTPUT"
}

test_referrers_in_deeper_and_nested_folders_are_rewritten() {
  local directory
  directory=$(fix_project)
  put "$directory/src/user/user.consts.ts" 'export const USER_LIMIT = 1;\n'
  put "$directory/src/admin/panel/panel.service.ts" "import { USER_LIMIT } from '../../user/user.consts';\nexport function readPanel(): number { return USER_LIMIT; }\n"
  put "$directory/src/user/profile/profile.service.ts" "import { USER_LIMIT } from '../user.consts';\nexport function readProfile(): number { return USER_LIMIT; }\n"
  commit_all "$directory"
  run_in "$directory" check --fix --all
  assert_match '^renamed src/user/user\.consts\.ts -> src/user/consts\.ts \(2 imports rewritten\)$' "$OUTPUT"
  assert_contains "$(cat "$directory/src/admin/panel/panel.service.ts")" "from '../../user/consts';"
  assert_contains "$(cat "$directory/src/user/profile/profile.service.ts")" "from '../consts';"
}

test_two_candidates_where_one_references_the_other() {
  local directory
  directory=$(fix_project)
  put "$directory/src/user/user.consts.ts" "import type { UserKind } from './user.types';\nexport const USER_KIND: UserKind = 'a';\n"
  put "$directory/src/user/user.types.ts" "export type UserKind = 'a';\n"
  commit_all "$directory"
  run_in "$directory" check --fix --all
  assert_match '^fix: 0 fixed, 2 renamed, 0 skipped$' "$OUTPUT"
  assert_file "$directory/src/user/consts.ts"
  assert_file "$directory/src/user/types.ts"
  assert_no_file "$directory/src/user/user.consts.ts"
  assert_contains "$(cat "$directory/src/user/consts.ts")" "from './types';"
}

test_a_file_name_with_a_space_is_renamed() {
  local directory
  directory=$(fix_project)
  put "$directory/src/user/user data.consts.ts" 'export const USER_LIMIT = 1;\n'
  put "$directory/src/user/user.service.ts" "import { USER_LIMIT } from './user data.consts';\nexport function readLimit(): number { return USER_LIMIT; }\n"
  commit_all "$directory"
  run_in "$directory" check --fix --all
  assert_contains "$OUTPUT" 'renamed src/user/user data.consts.ts -> src/user/consts.ts (1 imports rewritten)'
  assert_contains "$(cat "$directory/src/user/user.service.ts")" "from './consts';"
}

test_a_partial_reference_keeps_its_underscore() {
  local directory
  directory=$(fix_project)
  put "$directory/src/panel/_panel.module.scss" '.panel { color: blue; }\n'
  put "$directory/src/panel/theme.scss" "@import './_panel.module.scss';\n"
  commit_all "$directory"
  run_in "$directory" check --fix --all
  assert_file "$directory/src/panel/_panel.scss"
  assert_contains "$(cat "$directory/src/panel/theme.scss")" "@import './_panel.scss';"
}

# The paths under a folder whose name starts with .codemaster., other than .codemaster.json, outside .git.
leftover_temporaries() {
  find "$1" -name .git -prune -o -name '.codemaster.*' ! -name .codemaster.json -print
}

test_a_failed_move_restores_the_referrers() {
  local directory before
  directory=$(fix_project)
  put "$directory/src/user/user.consts.ts" 'export const USER_LIMIT = 1;\n'
  put "$directory/src/user/user.service.ts" "import { USER_LIMIT } from './user.consts';\nexport function readLimit(): number { return USER_LIMIT; }\n"
  commit_all "$directory"
  before=$(od -c "$directory/src/user/user.service.ts")
  : > "$directory/.git/index.lock"
  run_in "$directory" check --fix --all
  assert_match '^skipped src/user/user\.consts\.ts: could not move: .+' "$OUTPUT"
  assert_no_match '^renamed ' "$OUTPUT"
  assert_equal "$before" "$(od -c "$directory/src/user/user.service.ts")"
  assert_file "$directory/src/user/user.consts.ts"
  assert_equal "" "$(leftover_temporaries "$directory")"
}

test_super_is_not_destructured() {
  local directory content
  directory=$(fix_project '{"layout": "off"}')
  content='class Reader extends Base {\n  read(): string {\n    const name = super.name;\n    return name;\n  }\n}\n'
  put "$directory/src/read.ts" "$content"
  run_in "$directory" check --fix src/read.ts
  assert_equal "$(printf '%b' "$content")" "$(cat "$directory/src/read.ts")"
  assert_match '^fix: 0 fixed, 0 renamed, 0 skipped$' "$OUTPUT"
}

# subfolder_project: a git work tree whose codemaster project is pkg/, holding src/user/user.consts.ts.
subfolder_project() {
  local directory
  directory=$(mktemp -d "$TEST_TMP/subfolder.XXXXXX")
  mkdir -p "$directory/pkg"
  printf '%s' '{"layout": "modular"}' > "$directory/pkg/.codemaster.json"
  init_repository "$directory"
  put "$directory/pkg/src/user/user.consts.ts" 'export const USER_LIMIT = 1;\n'
  printf '%s\n' "$directory"
}

test_referrers_outside_a_subfolder_project_are_rewritten() {
  local directory
  directory=$(subfolder_project)
  put "$directory/other/x.ts" "import { USER_LIMIT } from '../pkg/src/user/user.consts';\nexport const LIMIT = USER_LIMIT;\n"
  commit_all "$directory"
  run_in "$directory/pkg" check --fix --all
  assert_match '^renamed src/user/user\.consts\.ts -> src/user/consts\.ts \(1 imports rewritten\)$' "$OUTPUT"
  assert_contains "$(cat "$directory/other/x.ts")" "from '../pkg/src/user/consts';"
  assert_file "$directory/pkg/src/user/consts.ts"
}

test_a_reference_outside_a_subfolder_project_is_reported_from_the_top_level() {
  local directory
  directory=$(subfolder_project)
  put "$directory/other/notes.md" "See user.consts for the limits.\n"
  commit_all "$directory"
  run_in "$directory/pkg" check --fix --all
  assert_match '^skipped src/user/user\.consts\.ts: referenced in other/notes\.md:1$' "$OUTPUT"
  assert_file "$directory/pkg/src/user/user.consts.ts"
}

test_a_symbolic_link_referrer_blocks_the_rename() {
  local directory
  directory=$(fix_project)
  mkdir -p "$TEST_TMP/outside"
  printf '%s\n' "import { USER_LIMIT } from './user.consts';" > "$TEST_TMP/outside/real.ts"
  put "$directory/src/user/user.consts.ts" 'export const USER_LIMIT = 1;\n'
  ln -s "$TEST_TMP/outside/real.ts" "$directory/src/user/link.ts"
  commit_all "$directory"
  run_in "$directory" check --fix --all
  assert_match '^skipped src/user/user\.consts\.ts: referenced through a symbolic link src/user/link\.ts$' "$OUTPUT"
  [ -L "$directory/src/user/link.ts" ] || fail "src/user/link.ts is no longer a symbolic link"
  assert_file "$directory/src/user/user.consts.ts"
  assert_equal "import { USER_LIMIT } from './user.consts';" "$(cat "$TEST_TMP/outside/real.ts")"
}

# unwritable_ast_grep <path>: an ast-grep that scans as the real one but whose -U pass writes nothing to locked.ts and fails.
unwritable_ast_grep() {
  local real
  real=$(bash -c '. "$1/lib/common.sh"; . "$1/lib/astgrep.sh"; cm_ensure_ast_grep 2> /dev/null; printf "%s" "$CM_AST_GREP"' _ "$PLUGIN_ROOT")
  [ -x "$real" ] || fail "no ast-grep to wrap"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'real=%q\n' "$real"
    printf '%s\n' 'case " $* " in *" -U "*) ;; *) exec "$real" "$@" ;; esac' \
      'kept=()' \
      'for argument in "$@"; do case "$argument" in *locked.ts) ;; *) kept+=("$argument") ;; esac; done' \
      '"$real" "${kept[@]}" > /dev/null 2>&1' \
      'printf "locked.ts: cannot write\n" >&2' \
      'exit 1'
  } > "$1"
  chmod +x "$1"
}

test_a_file_the_update_pass_cannot_write_is_not_fixed() {
  local directory
  directory=$(fix_project '{"layout": "off"}')
  unwritable_ast_grep "$TEST_TMP/ast-grep"
  export CODEMASTER_AST_GREP="$TEST_TMP/ast-grep"
  put "$directory/src/good.ts" 'const name = user.name;\n'
  put "$directory/src/locked.ts" 'const name = user.name;\n'
  run_in "$directory" check --fix src/good.ts src/locked.ts
  assert_equal 'const { name } = user;' "$(cat "$directory/src/good.ts")"
  assert_equal 'const name = user.name;' "$(cat "$directory/src/locked.ts")"
  assert_match '^fixed prefer-destructuring src/good\.ts:1$' "$OUTPUT"
  assert_no_match '^fixed prefer-destructuring src/locked\.ts' "$OUTPUT"
  assert_match '^fix: 1 fixed, 0 renamed, 0 skipped$' "$OUTPUT"
}

test_referrers_with_quotes_or_backslashes_in_their_names_are_rewritten() {
  local directory
  directory=$(fix_project)
  put "$directory/src/user/user.consts.ts" 'export const USER_LIMIT = 1;\n'
  printf '%s\n' "import { USER_LIMIT } from './user.consts';" > "$directory/src/user/we\"ird.ts"
  printf '%s\n' "import { USER_LIMIT } from './user.consts';" > "$directory/src/user/back\\slash.ts"
  commit_all "$directory"
  run_in "$directory" check --fix --all
  assert_match '^renamed src/user/user\.consts\.ts -> src/user/consts\.ts \(2 imports rewritten\)$' "$OUTPUT"
  assert_contains "$(cat "$directory/src/user/we\"ird.ts")" "from './consts';"
  assert_contains "$(cat "$directory/src/user/back\\slash.ts")" "from './consts';"
}

test_a_referrer_without_a_final_newline_keeps_it_that_way() {
  local directory
  directory=$(fix_project)
  put "$directory/src/user/user.consts.ts" 'export const USER_LIMIT = 1;\n'
  put "$directory/src/user/user.service.ts" "export function readLimit(): number { return USER_LIMIT; }\nimport { USER_LIMIT } from './user.consts';"
  commit_all "$directory"
  run_in "$directory" check --fix --all
  assert_contains "$(cat "$directory/src/user/user.service.ts")" "from './consts';"
  assert_equal ';' "$(tail -c 1 "$directory/src/user/user.service.ts")"
}

test_file_name_suffix_turned_off_renames_nothing() {
  local directory
  directory=$(fix_project '{"layout": "modular", "rules": {"file-name-suffix": "off"}}')
  put "$directory/src/user/user.consts.ts" 'export const USER_LIMIT = 1;\n'
  put "$directory/src/user/user.service.ts" "import { USER_LIMIT } from './user.consts';\nexport function readLimit(): number { return USER_LIMIT; }\n"
  put "$directory/src/admin/admin.consts.ts" 'export const ADMIN_LIMIT = 1;\n'
  put "$directory/README.md" "See admin.consts.\n"
  commit_all "$directory"
  run_in "$directory" check --fix --all
  assert_match '^fix: 0 fixed, 0 renamed, 0 skipped$' "$OUTPUT"
  assert_file "$directory/src/user/user.consts.ts"
  assert_file "$directory/src/admin/admin.consts.ts"
}

test_an_untracked_candidate_is_moved_without_git() {
  local directory
  directory=$(fix_project)
  put "$directory/src/user/user.service.ts" "import { USER_LIMIT } from './user.consts';\nexport function readLimit(): number { return USER_LIMIT; }\n"
  commit_all "$directory"
  put "$directory/src/user/user.consts.ts" 'export const USER_LIMIT = 1;\n'
  run_in "$directory" check --fix src/user/user.consts.ts
  assert_match '^renamed src/user/user\.consts\.ts -> src/user/consts\.ts \(1 imports rewritten\)$' "$OUTPUT"
  assert_file "$directory/src/user/consts.ts"
  assert_no_file "$directory/src/user/user.consts.ts"
  assert_match '^\?\? src/user/consts\.ts$' "$(git -C "$directory" status --porcelain)"
  assert_no_match '^R' "$(git -C "$directory" status --porcelain)"
}

test_two_references_on_one_line_are_both_rewritten() {
  local directory
  directory=$(fix_project)
  put "$directory/src/user/user.consts.ts" 'export const USER_LIMIT = 1;\n'
  put "$directory/src/user/index.ts" "import a from './user.consts'; export * from './user.consts';\n"
  commit_all "$directory"
  run_in "$directory" check --fix --all
  assert_match '^renamed src/user/user\.consts\.ts -> src/user/consts\.ts \(2 imports rewritten\)$' "$OUTPUT"
  assert_equal "import a from './consts'; export * from './consts';" "$(cat "$directory/src/user/index.ts")"
}

test_a_crlf_referrer_keeps_its_line_endings() {
  local directory
  directory=$(fix_project)
  put "$directory/src/user/user.consts.ts" 'export const USER_LIMIT = 1;\n'
  put "$directory/src/user/user.service.ts" "import { USER_LIMIT } from './user.consts';\r\nexport const LIMIT = USER_LIMIT;\r\n"
  commit_all "$directory"
  run_in "$directory" check --fix --all
  assert_equal "$(printf "import { USER_LIMIT } from './consts';\r\nexport const LIMIT = USER_LIMIT;\r\n" | od -c)" "$(od -c "$directory/src/user/user.service.ts")"
}

test_names_with_brackets_and_parentheses_are_renamed() {
  local directory
  directory=$(fix_project)
  put "$directory/src/user/[id].consts.ts" 'export const USER_LIMIT = 1;\n'
  put "$directory/src/user/user.service.ts" "import { USER_LIMIT } from './[id].consts';\nexport function readLimit(): number { return USER_LIMIT; }\n"
  put "$directory/src/admin/(group).consts.ts" 'export const ADMIN_LIMIT = 1;\n'
  put "$directory/src/admin/admin.service.ts" "import { ADMIN_LIMIT } from './(group).consts';\nexport function readAdmin(): number { return ADMIN_LIMIT; }\n"
  commit_all "$directory"
  run_in "$directory" check --fix --all
  assert_contains "$OUTPUT" 'renamed src/user/[id].consts.ts -> src/user/consts.ts (1 imports rewritten)'
  assert_contains "$OUTPUT" 'renamed src/admin/(group).consts.ts -> src/admin/consts.ts (1 imports rewritten)'
  assert_no_file "$directory/src/user/[id].consts.ts"
  assert_no_file "$directory/src/admin/(group).consts.ts"
  assert_contains "$(cat "$directory/src/user/user.service.ts")" "from './consts';"
  assert_contains "$(cat "$directory/src/admin/admin.service.ts")" "from './consts';"
}

test_json_carries_the_skipped_file_and_reason() {
  local directory
  directory=$(fix_project)
  put "$directory/src/user/user.consts.ts" 'export const USER_LIMIT = 1;\n'
  put "$directory/src/app.ts" "import { USER_LIMIT } from '@/user/user.consts';\nexport function readLimit(): number { return USER_LIMIT; }\n"
  commit_all "$directory"
  run_in "$directory" check --fix --json --all
  assert_contains "$OUTPUT" '"skipped":[{"file":"src/user/user.consts.ts","reason":"referenced in src/app.ts:1"}]'
}

test_a_css_module_import_outranks_an_unproved_mention() {
  local directory
  directory=$(fix_project)
  put "$directory/src/card/card.module.scss" '.card { color: red; }\n'
  put "$directory/src/card/card.tsx" "import styles from './card.module.scss';\nexport function Card() { return styles.card; }\n"
  put "$directory/README.md" "Styles live in card.module.scss.\n"
  commit_all "$directory"
  run_in "$directory" check --fix --all
  assert_match '^skipped src/card/card\.module\.scss: imported as a CSS module in src/card/card\.tsx:1$' "$OUTPUT"
}
