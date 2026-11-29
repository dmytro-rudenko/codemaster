# check --fix: applies prefer-destructuring and file-name-suffix renames before the check.
# Records in $CM_TMP/fixes, one per line, TAB-separated:
#   fixed<TAB><path><TAB><line>
#   renamed<TAB><old><TAB><new><TAB><imports rewritten>
#   skipped<TAB><path><TAB><reason>

# cm_fix_run <files file> <styles file>
cm_fix_run() {
  : > "$CM_TMP/fixes"
  cm_fix_destructuring "$1"
  cm_fix_renames "$1" "$2"
}

# cm_fix_destructuring <files file>: rewrites "const a = b.a" to "const { a } = b" in TS, TSX and JS files.
# Records a fix only for a file whose content the update pass changed.
cm_fix_destructuring() {
  local files="$1" language copy
  [ "$(cm_cfg rules/prefer-destructuring)" = "off" ] && return 0
  cm_roles < "$files" > "$CM_TMP/fix.roles"
  for language in typescript tsx javascript; do
    cm_awk -F '\t' -v language="$language" '$5 == language && $2 != "test" { print $1 }' "$CM_TMP/fix.roles" > "$CM_TMP/fix.files"
    [ -s "$CM_TMP/fix.files" ] || continue
    copy="$CM_TMP/fix-$language.yml"
    cm_rule_for_language "$CM_ROOT/rules/typescript/prefer-destructuring.yml" "$language" > "$copy"
    cm_fix_scan "$copy" --format github | cm_github_records | cm_awk -F '\t' '{ printf "fixed\t%s\t%d\n", $1, $2 }' > "$CM_TMP/fix.found"
    [ -s "$CM_TMP/fix.found" ] || continue
    cm_fix_checksums < "$CM_TMP/fix.found" > "$CM_TMP/fix.before"
    cm_fix_scan "$copy" -U > /dev/null
    cm_fix_checksums < "$CM_TMP/fix.found" > "$CM_TMP/fix.after"
    cm_awk -F '\t' '
      FILENAME == ARGV[1] { before[$1] = $2; next }
      FILENAME == ARGV[2] { after[$1] = $2; next }
      before[$2] != after[$2]' "$CM_TMP/fix.before" "$CM_TMP/fix.after" "$CM_TMP/fix.found" >> "$CM_TMP/fixes"
  done
}

# Reads fixed records on stdin; prints path<TAB>checksum for each file they name.
cm_fix_checksums() {
  local file
  cm_awk -F '\t' '!seen[$2]++ { print $2 }' | while IFS= read -r file; do
    printf '%s\t%s\n' "$file" "$(cksum 2> /dev/null < "$CM_PROJECT_ROOT/$file")"
  done
}

# cm_fix_scan <rule> <ast-grep options...>: scans $CM_TMP/fix.files from the project root.
cm_fix_scan() {
  local rule="$1"
  shift
  (cd "$CM_PROJECT_ROOT" && tr '\n' '\0' < "$CM_TMP/fix.files" | xargs -0 "$CM_AST_GREP" scan --rule "$rule" "$@" -- 2> /dev/null)
  return 0
}

# cm_fix_renames <files file> <styles file>: renames each file-name-suffix candidate whose every reference is proved.
# Rewrites both lists in place, the new path in place of the old one.
# Sets CM_FIX_TOP (the top of the git work tree) and CM_FIX_PREFIX (the project folder below it, with a final /, or "").
cm_fix_renames() {
  local files="$1" styles="$2" path line severity rule message
  [ "$(cm_cfg rules/file-name-suffix)" = "off" ] && return 0
  CM_FIX_TOP=$(cm_git rev-parse --show-toplevel)
  CM_FIX_PREFIX=$(cm_git rev-parse --show-prefix)
  cm_roles < "$files" > "$CM_TMP/fix.rename.roles"
  { cm_awk -F '\t' '$2 == "consts" || $2 == "interfaces"' "$CM_TMP/fix.rename.roles"
    [ -f "$styles" ] && cm_awk '{ printf "%s\tstyle\t-\t0\tstyle\n", $0 }' "$styles"
  } > "$CM_TMP/fix.rename.lines"
  cm_check_names < "$CM_TMP/fix.rename.lines" > "$CM_TMP/fix.candidates"
  while IFS="$(printf '\t')" read -r path line severity rule message <&3; do
    [ "$rule" = "file-name-suffix" ] || continue
    cm_fix_rename_file "$path" "${message#rename to }" "$files" "$styles"
  done 3< "$CM_TMP/fix.candidates"
}

# cm_fix_rename_file <old> <new> <files file> <styles file>: renames one candidate or records why it is skipped.
cm_fix_rename_file() {
  local old="$1" new="$2" files="$3" styles="$4" reason count
  reason=$(cm_fix_rename_precondition "$old" "$new")
  if [ -z "$reason" ] && ! cm_fix_references "$old" > "$CM_TMP/fix.references"; then
    reason="references are not checked outside git"
  fi
  [ -n "$reason" ] || reason=$(cm_fix_reference_blocker "$CM_TMP/fix.references")
  [ -n "$reason" ] || reason=$(cm_fix_apply_rename "$old" "$new")
  if [ -n "$reason" ]; then
    printf 'skipped\t%s\t%s\n' "$old" "$reason" >> "$CM_TMP/fixes"
    return 0
  fi
  count=$(grep -c '^proved' "$CM_TMP/fix.references")
  printf 'renamed\t%s\t%s\t%d\n' "$old" "$new" "$count" >> "$CM_TMP/fixes"
  cm_fix_replace_path "$files" "$old" "$new"
  [ -f "$styles" ] && cm_fix_replace_path "$styles" "$old" "$new"
  return 0
}

# cm_fix_rename_precondition <old> <new>: prints the skip reason found before references are read, or nothing.
cm_fix_rename_precondition() {
  local old="$1" new="$2" language
  if ! cm_is_repository; then
    printf 'references are not checked outside git\n'
    return 0
  fi
  if [ -e "$CM_PROJECT_ROOT/$new" ]; then
    printf 'target %s exists\n' "$new"
    return 0
  fi
  language=$(OLD="$old" cm_awk -F '\t' '$1 == ENVIRON["OLD"] { print $5; exit }' "$CM_TMP/fix.rename.lines")
  case "$language" in
    typescript|tsx|javascript|style) ;;
    *) printf 'references are not checked for %s\n' "$language" ;;
  esac
}

# cm_file_stem <path>: the file name without its last extension and, for .scss and .sass, without a leading _.
cm_file_stem() {
  local name="${1##*/}"
  case "$name" in
    *.scss|*.sass) name="${name#_}" ;;
  esac
  printf '%s\n' "${name%.*}"
}

# cm_fix_references <old>: prints the references.awk records for every line of the git work tree that holds the stem of old.
# Paths in the records are relative to the top of the work tree. Fails when git cannot list the files.
cm_fix_references() {
  local old="$CM_FIX_PREFIX$1" stem file
  stem=$(cm_file_stem "$old")
  git -C "$CM_FIX_TOP" ls-files -z --cached --others --exclude-standard > "$CM_TMP/fix.listed" 2> /dev/null || return 1
  printf '%s\n' '!(in_ignored_directory($0)) && $0 != ENVIRON["OLD"]' > "$CM_TMP/fix-scan.awk"
  tr '\0' '\n' < "$CM_TMP/fix.listed" | OLD="$old" cm_awk -f "$CM_AWK_DIR/util.awk" -f "$CM_AWK_DIR/lang.awk" -f "$CM_TMP/fix-scan.awk" > "$CM_TMP/fix.scanned"
  : > "$CM_TMP/fix.matched"
  [ -s "$CM_TMP/fix.scanned" ] && (cd "$CM_FIX_TOP" && tr '\n' '\0' < "$CM_TMP/fix.scanned" | xargs -0 grep -l -I -F -- "$stem" 2> /dev/null) > "$CM_TMP/fix.matched"
  while IFS= read -r file <&3; do
    grep -n -I -F -- "$stem" "$CM_FIX_TOP/$file" 2> /dev/null | FILE="$file" cm_awk '{ colon = index($0, ":"); printf "%s\t%s\t%s\n", ENVIRON["FILE"], substr($0, 1, colon - 1), substr($0, colon + 1) }'
  done 3< "$CM_TMP/fix.matched" | cm_awk_program references.awk -v old="$old" -v stem="$stem"
  return 0
}

# cm_fix_shown_path <path>: a path from the top of the work tree as reports show it, from the project root when it is inside the project.
cm_fix_shown_path() {
  case "$1" in
    "$CM_FIX_PREFIX"*) printf '%s\n' "${1#"$CM_FIX_PREFIX"}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

# cm_fix_reference_blocker <references file>: prints the skip reason: the first CSS module import,
# else the first unproved occurrence, else the first referrer that is a symbolic link; nothing when none blocks.
cm_fix_reference_blocker() {
  local kind file line
  IFS="$(printf '\t')" read -r kind file line <<EOF
$(cm_awk -F '\t' '
    $1 == "module" && module == "" { module = $0 }
    $1 == "unproved" && unproved == "" { unproved = $0 }
    END { if (module != "") print module; else if (unproved != "") print unproved }' "$1")
EOF
  case "$kind" in
    module) printf 'imported as a CSS module in %s:%s\n' "$(cm_fix_shown_path "$file")" "$line"; return 0 ;;
    unproved) printf 'referenced in %s:%s\n' "$(cm_fix_shown_path "$file")" "$line"; return 0 ;;
  esac
  cm_awk -F '\t' '!seen[$2]++ { print $2 }' "$1" > "$CM_TMP/fix.referrers"
  while IFS= read -r file <&3; do
    if [ -L "$CM_FIX_TOP/$file" ]; then
      printf 'referenced through a symbolic link %s\n' "$(cm_fix_shown_path "$file")"
      return 0
    fi
  done 3< "$CM_TMP/fix.referrers"
}

# cm_fix_apply_rename <old> <new>: rewrites the referrers, then moves old to new.
# On a failure every referrer is restored and the skip reason printed; prints nothing on success.
cm_fix_apply_rename() {
  local failed error
  if ! failed=$(cm_fix_rewrite_references "$2"); then
    printf 'could not rewrite %s\n' "$(cm_fix_shown_path "$failed")"
    return 0
  fi
  if ! error=$(cm_fix_move "$1" "$2"); then
    cm_fix_restore
    printf 'could not move: %s\n' "$error"
  fi
  return 0
}

# cm_fix_move <old> <new>: git mv when git tracks old, else mv. On failure prints the first line of the error and fails.
cm_fix_move() {
  local error
  if cm_git --literal-pathspecs ls-files --error-unmatch -- "$1" > /dev/null; then
    error=$(git -C "$CM_PROJECT_ROOT" mv -- "$1" "$2" 2>&1 > /dev/null) && return 0
  else
    error=$(mv -- "$CM_PROJECT_ROOT/$1" "$CM_PROJECT_ROOT/$2" 2>&1 > /dev/null) && return 0
  fi
  printf '%s\n' "$error" | cm_first_line
  return 1
}

# cm_fix_rewrite_references <new>: rewrites the proved occurrences in $CM_TMP/fix.references to the stem of new.
# Backs up each referrer first, into $CM_TMP/fix.backups. When one cannot be rewritten, restores them all,
# prints the referrer that failed and fails.
cm_fix_rewrite_references() {
  local stem file partial=0 count=0 backup
  stem=$(cm_file_stem "$1")
  case "$1" in
    *.scss|*.sass) partial=1 ;;
  esac
  : > "$CM_TMP/fix.backups"
  cm_awk -F '\t' '$1 == "proved" && !seen[$2]++ { print $2 }' "$CM_TMP/fix.references" > "$CM_TMP/fix.referrers"
  while IFS= read -r file <&3; do
    count=$((count + 1))
    backup="$CM_TMP/fix.backup.$count"
    if cp -p -- "$CM_FIX_TOP/$file" "$backup"; then
      printf '%s\t%s\n' "$backup" "$CM_FIX_TOP/$file" >> "$CM_TMP/fix.backups"
      cm_fix_rewrite_file "$file" "$stem" "$partial" && continue
    fi
    cm_fix_restore
    printf '%s\n' "$file"
    return 1
  done 3< "$CM_TMP/fix.referrers"
  return 0
}

# Restores every referrer listed in $CM_TMP/fix.backups byte for byte and removes the backups.
cm_fix_restore() {
  local backup target
  while IFS="$(printf '\t')" read -r backup target <&3; do
    cp -p -- "$backup" "$target" && rm -f -- "$backup"
  done 3< "$CM_TMP/fix.backups"
  : > "$CM_TMP/fix.backups"
}

# cm_fix_rewrite_file <file> <stem> <partial>: replaces each proved span of file, right to left within a line.
# With partial 1 a leading _ of the span stays; a missing final newline stays missing.
# Writes through a copy in the same folder, then mv; on failure removes the copy and fails.
cm_fix_rewrite_file() {
  local target="$CM_FIX_TOP/$1" temporary newline=1
  [ -n "$(tail -c 1 -- "$target")" ] && newline=0
  temporary=$(mktemp "$(dirname "$target")/.codemaster.XXXXXX" 2> /dev/null) || return 1
  if cp -p -- "$target" "$temporary" && cm_fix_rewrite_text "$1" "$2" "$3" "$newline" < "$target" > "$temporary" && mv -- "$temporary" "$target"; then
    return 0
  fi
  rm -f -- "$temporary"
  return 1
}

# cm_fix_rewrite_text <file> <stem> <partial> <newline>: prints stdin with the proved spans of file replaced;
# with newline 0 the last line ends without a newline.
cm_fix_rewrite_text() {
  FILE="$1" STEM="$2" PARTIAL="$3" NEWLINE="$4" cm_awk '
    FNR == NR {
      split($0, field, "\t")
      if (field[1] == "proved" && field[2] == ENVIRON["FILE"]) {
        count[field[3]]++
        start[field[3], count[field[3]]] = field[4]
        size[field[3], count[field[3]]] = field[5]
      }
      next
    }
    {
      text = $0
      for (position = count[FNR]; position >= 1; position--) {
        first = start[FNR, position]
        replacement = (ENVIRON["PARTIAL"] == 1 && substr(text, first, 1) == "_" ? "_" : "") ENVIRON["STEM"]
        text = substr(text, 1, first - 1) replacement substr(text, first + size[FNR, position])
      }
      if (started) {
        printf "%s\n", previous
      }
      previous = text
      started = 1
    }
    END {
      if (started) {
        printf "%s%s", previous, (ENVIRON["NEWLINE"] == 1 ? "\n" : "")
      }
    }' "$CM_TMP/fix.references" -
}

# cm_fix_replace_path <list file> <old> <new>: replaces the line old with new.
cm_fix_replace_path() {
  OLD="$2" NEW="$3" cm_awk '{ print ($0 == ENVIRON["OLD"] ? ENVIRON["NEW"] : $0) }' "$1" > "$1.new" && mv -- "$1.new" "$1"
}

# Prints the records of $CM_TMP/fixes in order, then the "fix:" totals.
cm_fix_print_text() {
  cm_awk -F '\t' '
    $1 == "fixed" { fixed++; printf "fixed prefer-destructuring %s:%d\n", $2, $3 }
    $1 == "renamed" { renamed++; printf "renamed %s -> %s (%d imports rewritten)\n", $2, $3, $4 }
    $1 == "skipped" { skipped++; printf "skipped %s: %s\n", $2, $3 }
    END { printf "fix: %d fixed, %d renamed, %d skipped\n", fixed, renamed, skipped }' "$CM_TMP/fixes"
}
