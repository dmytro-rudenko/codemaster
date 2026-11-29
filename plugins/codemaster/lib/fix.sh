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

# Replaced by the file-name-suffix renames.
cm_fix_renames() { return 0; }

# Prints the records of $CM_TMP/fixes in order, then the "fix:" totals.
cm_fix_print_text() {
  cm_awk -F '\t' '
    $1 == "fixed" { fixed++; printf "fixed prefer-destructuring %s:%d\n", $2, $3 }
    $1 == "renamed" { renamed++; printf "renamed %s -> %s (%d imports rewritten)\n", $2, $3, $4 }
    $1 == "skipped" { skipped++; printf "skipped %s: %s\n", $2, $3 }
    END { printf "fix: %d fixed, %d renamed, %d skipped\n", fixed, renamed, skipped }' "$CM_TMP/fixes"
}
