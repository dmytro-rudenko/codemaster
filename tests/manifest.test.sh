# The plugin's own files: manifests, hooks, skills, README.

frontmatter() {
  awk 'NR == 1 && $0 == "---" { inside = 1; next } inside && $0 == "---" { exit } inside { print }' "$PLUGIN_ROOT/$1"
}

repo_json_value() {
  awk -f "$PLUGIN_ROOT/lib/awk/json.awk" "$REPO_ROOT/$1" | awk -F '\t' -v path="$2" '$1 == path { print $3 }'
}

json_value() {
  awk -f "$PLUGIN_ROOT/lib/awk/json.awk" "$PLUGIN_ROOT/$1" | awk -F '\t' -v path="$2" '$1 == path { print $3 }'
}

test_plugin_manifest() {
  assert_equal "codemaster" "$(json_value .claude-plugin/plugin.json name)"
  assert_equal "0.5.0" "$(json_value .claude-plugin/plugin.json version)"
  assert_equal "" "$(json_value .claude-plugin/plugin.json hooks)"
  assert_equal "codemaster" "$(repo_json_value .claude-plugin/marketplace.json plugins/0/name)"
  assert_equal "0.5.0" "$(repo_json_value .claude-plugin/marketplace.json plugins/0/version)"
  assert_equal "./plugins/codemaster" "$(repo_json_value .claude-plugin/marketplace.json plugins/0/source)"
}

test_no_bin_folder_for_claude_ai() {
  # claude.ai refuses plugins with a top-level bin/: its executables are not shown on the approval surface.
  assert_no_file "$PLUGIN_ROOT/bin"
}

test_hooks_run_the_bash_cli() {
  local stop session
  stop=$(json_value hooks/hooks.json hooks/Stop/0/hooks/0/command)
  session=$(json_value hooks/hooks.json hooks/SessionStart/0/hooks/0/command)
  assert_equal '"${CLAUDE_PLUGIN_ROOT}/hooks/stop.sh"' "$(printf '%s' "$stop" | sed 's/\\"/"/g')"
  assert_equal '"${CLAUDE_PLUGIN_ROOT}/hooks/session-start.sh"' "$(printf '%s' "$session" | sed 's/\\"/"/g')"
  assert_contains "$(cat "$PLUGIN_ROOT/hooks/stop.sh")" 'cli/codemaster.sh" hook-stop'
  assert_contains "$(cat "$PLUGIN_ROOT/hooks/session-start.sh")" 'cli/codemaster.sh" hook-session-start'
  assert_not_contains "$stop$session" "node"
}

test_skills_carry_their_names_and_versions() {
  assert_match '^name: codemaster$' "$(frontmatter skills/codemaster/SKILL.md)"
  assert_match '^version: 0\.5\.0$' "$(frontmatter skills/codemaster/SKILL.md)"
  assert_match '^name: codemaster-audit$' "$(frontmatter skills/codemaster-audit/SKILL.md)"
  assert_match '^version: 0\.5\.0$' "$(frontmatter skills/codemaster-audit/SKILL.md)"
  assert_match '^name: finish$' "$(frontmatter skills/finish/SKILL.md)"
  assert_match '^version: 0\.5\.0$' "$(frontmatter skills/finish/SKILL.md)"
}

test_readme_in_english_with_an_install_section() {
  assert_match '^## Install$' "$(cat "$REPO_ROOT/README.md")"
}

test_no_node_toolchain_is_left() {
  assert_no_file "$PLUGIN_ROOT/package.json"
  assert_equal "" "$(cd "$REPO_ROOT" && git ls-files | grep -E '(^|/)node_modules/|(^|/)src/|\.ts$' | grep -v '^tests/fixtures/')"
}

test_docs_name_the_bash_cli() {
  local file
  assert_not_contains "$(cat "$REPO_ROOT/README.md")" "codemaster.ts"
  for file in skills/codemaster/SKILL.md skills/codemaster-audit/SKILL.md skills/finish/SKILL.md skills/codemaster/references/rules.md skills/codemaster/references/tournament.md skills/codemaster/references/libraries.md; do
    assert_not_contains "$(cat "$PLUGIN_ROOT/$file")" "codemaster.ts"
  done
}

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
  assert_match '^codemaster: [0-9]+ errors, [0-9]+ warnings in [0-9]+ files$' "$output"
  assert_no_match '^error .* plugins/codemaster/lib/' "$output"
}

test_finish_points_to_the_references_of_the_codemaster_skill() {
  local skill mention name
  skill="$PLUGIN_ROOT/skills/finish/SKILL.md"
  for mention in $(grep -o '[^`( ]*references/[A-Za-z0-9_-]*\.md' "$skill"); do
    name=${mention##*references/}
    case "$mention" in
      "skills/codemaster/references/$name" | '${CLAUDE_PLUGIN_ROOT}/skills/codemaster/references/'"$name") ;;
      *) fail "finish SKILL.md mentions [$mention], not skills/codemaster/references/$name" ;;
    esac
    assert_file "$PLUGIN_ROOT/skills/codemaster/references/$name"
  done
}

test_the_audit_skill_confirms_with_finish_done() {
  assert_contains "$(cat "$PLUGIN_ROOT/skills/codemaster-audit/SKILL.md")" "finish --done"
}
