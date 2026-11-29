# references.awk: which occurrences of a file name are proved references.

classify() {
  # classify <old> <stem> <file> <text>
  printf '%s\t1\t%s\n' "$3" "$4" | awk -f "$PLUGIN_ROOT/lib/awk/util.awk" -f "$PLUGIN_ROOT/lib/awk/references.awk" -v old="$1" -v stem="$2" | cut -f 1,2,3
}

test_proved_forms() {
  local text
  for text in "import { a } from './user.consts';" "const v = require(\"./user.consts\");" "export * from './user.consts';" "import './user.consts.ts';" "const m = import('./user.consts.js');"; do
    assert_equal "proved	src/user/a.ts	1" "$(classify src/user/user.consts.ts user.consts src/user/a.ts "$text")" "$text"
  done
  assert_equal "proved	src/admin/b.ts	1" "$(classify src/user/user.consts.ts user.consts src/admin/b.ts "import x from '../user/user.consts';")"
}

test_unproved_forms() {
  local text
  for text in "import x from '@/user/user.consts';" "// see ./user.consts" "const p = './user.consts';" "import x from './other/user.consts';"; do
    assert_equal "unproved	src/user/a.ts	1" "$(classify src/user/user.consts.ts user.consts src/user/a.ts "$text")" "$text"
  done
  assert_equal "unproved	README.md	1" "$(classify src/user/user.consts.ts user.consts README.md "import x from './user.consts';")"
}

test_a_longer_name_is_not_an_occurrence() {
  assert_equal "proved	src/user/a.ts	1" "$(classify src/user/user.consts.ts user.consts src/user/a.ts "import x from './user.consts';")"
  assert_equal "" "$(classify src/user/user.consts.ts user.consts src/user/a.ts "import x from './admin-user.consts';")"
  assert_equal "" "$(classify src/user/user.consts.ts user.consts src/user/a.ts "import x from './user.constsExtra';")"
}

test_styles_and_css_modules() {
  assert_equal "proved	src/card/theme.scss	1" "$(classify src/card/card.module.scss card.module src/card/theme.scss '@use "./card.module";')"
  assert_equal "module	src/card/card.tsx	1" "$(classify src/card/card.module.scss card.module src/card/card.tsx "import styles from './card.module.scss';")"
  assert_equal "proved	src/panel/theme.scss	1" "$(classify src/panel/_panel.module.scss panel.module src/panel/theme.scss "@use './panel.module';")"
  assert_equal "proved	src/panel/theme.scss	1" "$(classify src/panel/_panel.module.scss panel.module src/panel/theme.scss "@import './_panel.module.scss';")"
}

test_start_and_length_point_at_the_name() {
  assert_equal "proved	src/user/a.ts	1	22	11" "$(printf 'src/user/a.ts\t1\timport { a } from %s;\n' "'./user.consts'" | awk -f "$PLUGIN_ROOT/lib/awk/util.awk" -f "$PLUGIN_ROOT/lib/awk/references.awk" -v old=src/user/user.consts.ts -v stem=user.consts)"
}
