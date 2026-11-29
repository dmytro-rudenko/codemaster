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
