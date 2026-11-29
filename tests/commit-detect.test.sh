# lib/gate.sh: which Bash commands are a git commit, and where.

detect() {
  ( CM_ROOT="$PLUGIN_ROOT" bash -c '. "$CM_ROOT/lib/common.sh"; . "$CM_ROOT/lib/gate.sh"; cm_commit_directory "$1" "$2"' _ "$1" "$2" )
}

test_commits_and_their_directories() {
  assert_equal "/repo" "$(detect /repo 'git commit -m x')"
  assert_equal "/repo/sub" "$(detect /repo 'cd sub && git commit -am x')"
  assert_equal "/other" "$(detect /repo 'cd /other; git commit')"
  assert_equal "/repo/sub" "$(detect /repo 'git -C sub commit -m x')"
  assert_equal "/repo" "$(detect /repo 'GIT_AUTHOR_NAME=a git commit -m x')"
  assert_equal "/repo" "$(detect /repo 'git --no-pager -c user.name=a commit')"
  assert_equal "/repo" "$(detect /repo 'git status | cat
git commit --amend')"
}

test_not_commits() {
  local command output status
  for command in 'git status' 'echo "git commit"' 'git log --grep commit' 'git commit-tree HEAD^{tree}' 'gitx commit' ''; do
    status=0
    output=$(detect /repo "$command") || status=$?
    [ "$status" -eq 1 ] || fail "status $status for [$command]"
    assert_equal "" "$output"
  done
  return 0
}

test_a_heredoc_body_is_not_a_commit() {
  local output status
  status=0
  output=$(detect /repo 'cat > notes.md <<EOF
git commit -m x
EOF') || status=$?
  assert_equal 1 "$status" "heredoc body"
  assert_equal "" "$output"
}

test_a_subshell_cd_moves_the_commit() {
  assert_equal "/repo/sub" "$(detect /repo '(cd sub && git commit -m x)')"
}
