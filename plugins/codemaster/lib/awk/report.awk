# Applies rule settings to findings and prints them. The first input file is the flat config;
# then findings "file<TAB>line<TAB>severity<TAB>rule<TAB>message", already sorted.
# -v format=text|json|hook -v files=<number of checked files>
# -v fixes=<check --fix records file>: adds "fixes" to the JSON; empty leaves it out.
# POSIX awk, with util.awk and cfg.awk.

BEGIN {
  FS = "\t"
}

FNR == NR {
  cfg_store()
  next
}

{
  rule_setting($4)
  if (!rule_enabled) {
    next
  }
  severity = rule_explicit ? rule_severity : $3
  if (severity == "error") {
    errors++
  } else {
    warnings++
  }
  total++
  if (format == "json") {
    item = "{\"severity\":" json_quote(severity) ",\"ruleId\":" json_quote($4) ",\"file\":" json_quote($1) ",\"line\":" ($2 + 0) ",\"message\":" json_quote($5)
    if (rule_reason != "") {
      item = item ",\"reason\":" json_quote(rule_reason)
    }
    items = items (total > 1 ? "," : "") item "}"
  } else {
    printf "%s %s %s:%d %s\n", severity, $4, $1, $2, $5
  }
}

# The "fixes" JSON object from the TAB records of check --fix.
function fixes_json(    record, parts, fixed, renamed, skipped) {
  fixed = ""; renamed = ""; skipped = ""
  while ((getline record < fixes) > 0) {
    split(record, parts, "\t")
    if (parts[1] == "fixed") {
      fixed = fixed (fixed != "" ? "," : "") "{\"file\":" json_quote(parts[2]) ",\"line\":" (parts[3] + 0) "}"
    } else if (parts[1] == "renamed") {
      renamed = renamed (renamed != "" ? "," : "") "{\"from\":" json_quote(parts[2]) ",\"to\":" json_quote(parts[3]) ",\"imports\":" (parts[4] + 0) "}"
    } else if (parts[1] == "skipped") {
      skipped = skipped (skipped != "" ? "," : "") "{\"file\":" json_quote(parts[2]) ",\"reason\":" json_quote(parts[3]) "}"
    }
  }
  close(fixes)
  return ",\"fixes\":{\"fixed\":[" fixed "],\"renamed\":[" renamed "],\"skipped\":[" skipped "]}"
}

END {
  if (format == "json") {
    printf "{\"findings\":[%s]%s,\"summary\":{\"errors\":%d,\"warnings\":%d,\"files\":%d}}\n", items, (fixes != "" ? fixes_json() : ""), errors, warnings, files
  } else if (format == "text") {
    printf "codemaster: %d errors, %d warnings in %d files\n", errors, warnings, files
  } else {
    printf "@@summary\t%d\t%d\n", errors, warnings
  }
}
