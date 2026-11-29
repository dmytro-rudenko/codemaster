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
cm_fix_destructuring() {
  local files="$1" language copy
  [ "$(cm_cfg rules/prefer-destructuring)" = "off" ] && return 0
  cm_roles < "$files" > "$CM_TMP/fix.roles"
  for language in typescript tsx javascript; do
    cm_awk -F '\t' -v language="$language" '$5 == language && $2 != "test" { print $1 }' "$CM_TMP/fix.roles" > "$CM_TMP/fix.files"
    [ -s "$CM_TMP/fix.files" ] || continue
    copy="$CM_TMP/fix-$language.yml"
    sed "s/^language: .*/language: $language/" "$CM_ROOT/rules/typescript/prefer-destructuring.yml" > "$copy"
    cm_fix_scan "$copy" --format github | cm_awk '
      /^::[a-z]+ / {
        properties = substr($0, index($0, " ") + 1)
        properties = substr(properties, 1, index(properties, "::") - 1)
        count = split(properties, parts, ",")
        file = ""; line = 1
        for (position = 1; position <= count; position++) {
          if (parts[position] ~ /^file=/) file = substr(parts[position], 6)
          else if (parts[position] ~ /^line=/) line = substr(parts[position], 6)
        }
        printf "fixed\t%s\t%d\n", file, line
      }' >> "$CM_TMP/fixes"
    cm_fix_scan "$copy" -U > /dev/null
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
cm_fix_renames() {
  local files="$1" styles="$2" path line severity rule message
  [ "$(cm_cfg rules/file-name-suffix)" = "off" ] && return 0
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
  [ -n "$reason" ] || reason=$(cm_fix_reference_blocker < "$CM_TMP/fix.references")
  if [ -n "$reason" ]; then
    printf 'skipped\t%s\t%s\n' "$old" "$reason" >> "$CM_TMP/fixes"
    return 0
  fi
  cm_fix_rewrite_references "$new"
  count=$(grep -c '^proved' "$CM_TMP/fix.references")
  if cm_git ls-files --error-unmatch -- "$old" > /dev/null; then
    cm_git mv -- "$old" "$new"
  else
    mv -- "$CM_PROJECT_ROOT/$old" "$CM_PROJECT_ROOT/$new"
  fi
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

# cm_fix_references <old>: prints the references.awk records for every line of the project that holds the stem of old.
# Fails when git cannot list the files.
cm_fix_references() {
  local old="$1" stem file
  stem=$(cm_file_stem "$old")
  cm_git -c core.quotePath=false ls-files --cached --others --exclude-standard > "$CM_TMP/fix.listed" || return 1
  printf '%s\n' '!(in_ignored_directory($0)) && $0 != ENVIRON["OLD"]' > "$CM_TMP/fix-scan.awk"
  OLD="$old" cm_awk -f "$CM_AWK_DIR/util.awk" -f "$CM_AWK_DIR/lang.awk" -f "$CM_TMP/fix-scan.awk" "$CM_TMP/fix.listed" > "$CM_TMP/fix.scanned"
  : > "$CM_TMP/fix.matched"
  [ -s "$CM_TMP/fix.scanned" ] && (cd "$CM_PROJECT_ROOT" && tr '\n' '\0' < "$CM_TMP/fix.scanned" | xargs -0 grep -l -I -F -- "$stem" 2> /dev/null) > "$CM_TMP/fix.matched"
  while IFS= read -r file <&3; do
    grep -n -I -F -- "$stem" "$CM_PROJECT_ROOT/$file" 2> /dev/null | FILE="$file" cm_awk '{ colon = index($0, ":"); printf "%s\t%s\t%s\n", ENVIRON["FILE"], substr($0, 1, colon - 1), substr($0, colon + 1) }'
  done 3< "$CM_TMP/fix.matched" | cm_awk_program references.awk -v old="$old" -v stem="$stem"
  return 0
}

# Reads references.awk records on stdin; prints the skip reason: the first CSS module import, else the first unproved occurrence.
cm_fix_reference_blocker() {
  cm_awk -F '\t' '
    $1 == "module" && module == "" { module = "imported as a CSS module in " $2 ":" $3 }
    $1 == "unproved" && unproved == "" { unproved = "referenced in " $2 ":" $3 }
    END { if (module != "") print module; else if (unproved != "") print unproved }'
}

# cm_fix_rewrite_references <new>: rewrites the proved occurrences in $CM_TMP/fix.references to the stem of new.
cm_fix_rewrite_references() {
  local stem file partial=0
  stem=$(cm_file_stem "$1")
  case "$1" in
    *.scss|*.sass) partial=1 ;;
  esac
  cm_awk -F '\t' '$1 == "proved" && !seen[$2]++ { print $2 }' "$CM_TMP/fix.references" > "$CM_TMP/fix.referrers"
  while IFS= read -r file <&3; do
    cm_fix_rewrite_file "$file" "$stem" "$partial"
  done 3< "$CM_TMP/fix.referrers"
}

# cm_fix_rewrite_file <file> <stem> <partial>: replaces each proved span of file, right to left within a line.
# With partial 1 a leading _ of the span stays. Writes through a copy in the same folder, then mv.
cm_fix_rewrite_file() {
  local target="$CM_PROJECT_ROOT/$1" temporary
  temporary=$(mktemp "$(dirname "$target")/.codemaster.XXXXXX") || return 1
  cp -p -- "$target" "$temporary"
  FILE="$1" STEM="$2" PARTIAL="$3" cm_awk '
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
      print text
    }' "$CM_TMP/fix.references" "$target" > "$temporary" && mv -- "$temporary" "$target"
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
