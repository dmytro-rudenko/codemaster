# Classifies each occurrence of a file's name as a proved reference to that file or not. POSIX awk; load after util.awk.
# Input lines: file<TAB>line<TAB>text (text may hold tabs). Variables: old (path from the project root), stem (name to look for).
# Output per occurrence: proved<TAB>file<TAB>line<TAB>start<TAB>length, module<TAB>file<TAB>line or unproved<TAB>file<TAB>line.
# start and length cover the part of the specifier to replace: the name without its extension, with the leading _ if it was there.

BEGIN {
  if (stem == "") {
    exit
  }
  old_is_partial_style = old ~ /\.(scss|sass)$/
  old_is_css_module = path_basename(old) ~ /\.module\.(css|scss|sass|less)$/
  collect_targets()
}

# Every path a specifier may normalise to and still mean old.
function collect_targets(    without_extension, extension, name, prefix) {
  without_extension = old
  sub(/\.[^.\/]*$/, "", without_extension)
  targets[old] = 1
  targets[without_extension] = 1
  if (old ~ /\.ts$/) {
    targets[without_extension ".js"] = 1
  }
  if (old ~ /\.tsx$/) {
    targets[without_extension ".jsx"] = 1
  }
  if (!old_is_partial_style) {
    return
  }
  extension = substr(old, length(without_extension) + 1)
  name = path_basename(without_extension)
  sub(/^_/, "", name)
  prefix = path_dirname(old) == "." ? "" : path_dirname(old) "/"
  targets[prefix name] = 1
  targets[prefix name extension] = 1
  targets[prefix "_" name] = 1
  targets[prefix "_" name extension] = 1
}

# directory joined with specifier, without . and with .. removing the segment before it; "" when .. climbs above the root.
function normalized(directory, specifier,    parts, count, position, stack, depth, out) {
  count = split(directory "/" specifier, parts, "/")
  depth = 0
  for (position = 1; position <= count; position++) {
    if (parts[position] == "" || parts[position] == ".") {
      continue
    }
    if (parts[position] != "..") {
      stack[++depth] = parts[position]
      continue
    }
    if (depth == 0) {
      return ""
    }
    depth--
  }
  out = ""
  for (position = 1; position <= depth; position++) {
    out = out (position > 1 ? "/" : "") stack[position]
  }
  return out
}

function is_name_character(character) {
  return character ~ /^[A-Za-z0-9_-]$/
}

function is_identifier_character(character) {
  return character ~ /^[A-Za-z0-9_$]$/
}

# Position where the occurrence of stem at start begins: start, or the _ before it for a style partial; 0 when it is not an occurrence.
function occurrence_start(text, start,    before, after) {
  after = substr(text, start + length(stem), 1)
  if (is_name_character(after)) {
    return 0
  }
  before = start > 1 ? substr(text, start - 1, 1) : ""
  if (!is_name_character(before)) {
    return start
  }
  if (old_is_partial_style && before == "_" && !is_name_character(start > 2 ? substr(text, start - 2, 1) : "")) {
    return start - 1
  }
  return 0
}

# Position of the quote opening the '…' or "…" literal that holds position, or 0; sets literal_end to its closing quote.
function literal_around(text, position,    total, cursor, character, quote, opening) {
  quote = ""
  total = length(text)
  for (cursor = 1; cursor <= total; cursor++) {
    character = substr(text, cursor, 1)
    if (quote == "") {
      if (cursor >= position) {
        return 0
      }
      if (character == "'" || character == "\"") {
        quote = character
        opening = cursor
      }
    } else if (character == "\\") {
      cursor++
    } else if (character == quote) {
      if (position < cursor) {
        literal_end = cursor
        return opening
      }
      quote = ""
    }
  }
  return 0
}

function ends_with_keyword(text, keyword,    size) {
  size = length(text) - length(keyword)
  if (size < 0 || substr(text, size + 1) != keyword) {
    return 0
  }
  return size == 0 || !is_identifier_character(substr(text, size, 1))
}

# Whether the text before a literal is from, import, import(, require(, @import, @use or @forward.
function is_import_position(before) {
  sub(/[ \t]+$/, "", before)
  if (before ~ /\($/) {
    sub(/[ \t]*\($/, "", before)
    return ends_with_keyword(before, "import") || ends_with_keyword(before, "require")
  }
  return ends_with_keyword(before, "from") || ends_with_keyword(before, "import") || ends_with_keyword(before, "@use") || ends_with_keyword(before, "@forward")
}

# Whether the occurrence from replace_start to name_end (exclusive) is the last segment of a relative specifier that means old.
function is_proved(file, text, replace_start, name_end,    opening, specifier) {
  if (file !~ /\.(ts|tsx|js|jsx|mjs|cjs|css|scss|sass|less)$/) {
    return 0
  }
  opening = literal_around(text, replace_start)
  if (opening == 0 || name_end > literal_end || substr(text, replace_start - 1, 1) != "/") {
    return 0
  }
  if (index(substr(text, name_end, literal_end - name_end), "/") > 0 || !is_import_position(substr(text, 1, opening - 1))) {
    return 0
  }
  specifier = substr(text, opening + 1, literal_end - opening - 1)
  if (specifier !~ /^\.\.?\//) {
    return 0
  }
  return normalized(path_dirname(file), specifier) in targets
}

function report_occurrence(file, line, text, start,    replace_start, name_end) {
  replace_start = occurrence_start(text, start)
  if (replace_start == 0) {
    return
  }
  name_end = start + length(stem)
  if (!is_proved(file, text, replace_start, name_end)) {
    printf "unproved\t%s\t%s\n", file, line
  } else if (old_is_css_module && file ~ /\.(ts|tsx|js|jsx|mjs|cjs)$/) {
    printf "module\t%s\t%s\n", file, line
  } else {
    printf "proved\t%s\t%s\t%d\t%d\n", file, line, replace_start, name_end - replace_start
  }
}

{
  first_tab = index($0, "\t")
  rest = substr($0, first_tab + 1)
  second_tab = index(rest, "\t")
  if (first_tab == 0 || second_tab == 0) {
    next
  }
  file = substr($0, 1, first_tab - 1)
  line = substr(rest, 1, second_tab - 1)
  text = substr(rest, second_tab + 1)
  offset = 0
  while ((found = index(substr(text, offset + 1), stem)) > 0) {
    offset += found
    report_occurrence(file, line, text, offset)
  }
}
