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

# Hash of .codemaster.json and .codemaster.local.json together; a missing file counts as empty.
cm_config_hash() {
  {
    cat "$CM_PROJECT_ROOT/$CM_CONFIG_FILE" 2>/dev/null
    printf '%s\n' '--local--'
    cat "$CM_PROJECT_ROOT/$CM_CONFIG_LOCAL_FILE" 2>/dev/null
  } | git hash-object --stdin 2>/dev/null
}

# cm_open_findings_read <file>: "path<TAB>hash<TAB>errors" of a readable state file written under the current config.
# Prints nothing for a missing, unreadable or stale file; the exit status carries no meaning.
cm_open_findings_read() {
  local file="$1"
  cm_json_flat "$file" > "$CM_TMP/open.flat" 2>/dev/null || return
  [ "$(cm_flat_type "" < "$CM_TMP/open.flat")" = "{" ] || return
  [ "$(cm_flat_get configHash < "$CM_TMP/open.flat")" = "$(cm_config_hash)" ] || return
  cm_awk -F '\t' '
    function decoded(key) { gsub(/%2F/, "/", key); gsub(/%09/, "\t", key); gsub(/%25/, "%", key); return key }
    $1 ~ /^files\/[^\/]+\/(hash|errors)$/ {
      split($1, parts, "/")
      if (!(parts[2] in seen)) { seen[parts[2]] = 1; order[++count] = parts[2] }
      field[parts[2], parts[3]] = $3
    }
    END {
      for (position = 1; position <= count; position++) {
        key = order[position]
        if (field[key, "hash"] != "" && field[key, "errors"] ~ /^[0-9]+$/) print decoded(key) "\t" field[key, "hash"] "\t" field[key, "errors"]
      }
    }' "$CM_TMP/open.flat"
}

# cm_open_findings_write <file> <checked paths file> <findings file>: replaces the entries of the checked paths.
cm_open_findings_write() {
  local file="$1" checked="$2" findings="$3" path
  cm_open_findings_read "$file" > "$CM_TMP/open.old"
  cm_awk -F '\t' '$3 == "error" { count[$1]++ } END { for (path in count) print path "\t" count[path] }' "$findings" > "$CM_TMP/open.errors"
  : > "$CM_TMP/open.hashes"
  while IFS="$(printf '\t')" read -r path _; do
    [ -n "$path" ] || continue
    printf '%s\t%s\n' "$path" "$(cm_hash_file "$CM_PROJECT_ROOT/$path")" >> "$CM_TMP/open.hashes"
  done < "$CM_TMP/open.errors"
  cm_awk -F '\t' -v checked="$checked" -v errors="$CM_TMP/open.errors" -v hashes="$CM_TMP/open.hashes" -v config="$(cm_config_hash)" '
    function quoted(text) { gsub(/\\/, "\\\\", text); gsub(/"/, "\\\"", text); return "\"" text "\"" }
    BEGIN {
      while ((getline line < checked) > 0) is_checked[line] = 1
      while ((getline line < hashes) > 0) { split(line, parts, "\t"); hash[parts[1]] = parts[2] }
      while ((getline line < errors) > 0) { split(line, parts, "\t"); entry[parts[1]] = hash[parts[1]] "\t" parts[2] }
    }
    !($1 in is_checked) && !($1 in entry) { entry[$1] = $2 "\t" $3 }
    END {
      count = 0
      for (path in entry) keys[++count] = path
      for (position = 2; position <= count; position++) {
        item = keys[position]; slot = position - 1
        while (slot > 0 && keys[slot] > item) { keys[slot + 1] = keys[slot]; slot-- }
        keys[slot + 1] = item
      }
      printf "{\n  \"configHash\": %s,\n  \"files\": {", quoted(config)
      for (position = 1; position <= count; position++) {
        split(entry[keys[position]], parts, "\t")
        printf "%s\n    %s: {\"hash\": %s, \"errors\": %d}", (position > 1 ? "," : ""), quoted(keys[position]), quoted(parts[1]), parts[2]
      }
      print (count > 0 ? "\n  }\n}" : "}\n}")
    }' "$CM_TMP/open.old" > "$CM_TMP/open.json" && cm_write_atomic "$file" < "$CM_TMP/open.json"
}
