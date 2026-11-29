---
name: finish
version: 0.5.0
description: Use before git commit, when the codemaster commit gate denies a commit, or when the user runs /codemaster:finish. Runs the function tournament, the library digest and coverage for the branch, then confirms coverage with finish --done.
---

# codemaster finish

The commit gate denies `git commit` while `finish --status` lists open checks. Every command is `bash "${CLAUDE_PLUGIN_ROOT}/cli/codemaster.sh" <subcommand>`, run from the project root.

1. Run `finish --status`. Each line names an open check: `errors`, `tournament`, `libraries`, `coverage`.
2. `errors`: fix them as steps 1 and 2 of the `codemaster` skill say (`codemaster:codemaster`), including the `rules.<id>` + `reason` escape for a finding that contradicts a project rule.
3. For each tournament candidate (`<file>:<line> <functionName> complexity=<c> lines=<l>`):
   1. Create `<scratchpad>/tournament/<functionName>/` and write `first.<ext>`, `readable.<ext>`, `optimized.<ext>` (the extension of the function's language), `cases.json` and `target.json` in it, as described in `${CLAUDE_PLUGIN_ROOT}/skills/codemaster/references/tournament.md`.
   2. Run `bash "${CLAUDE_PLUGIN_ROOT}/cli/codemaster.sh" tournament <dir>`.
   3. Move the printed `winner: <variant>` into the code, in place of the function. `winner: none` (exit 1) means every variant failed a case: fix the cases or the variants and run again.
   4. Run the project's tests.
   5. Run `bash "${CLAUDE_PLUGIN_ROOT}/cli/codemaster.sh" tournament --done <dir>`.
   - A function that cannot be isolated (closure over module state, path aliases) is skipped: `bash "${CLAUDE_PLUGIN_ROOT}/cli/codemaster.sh" tournament --skip <file>#<name> --reason "<text>"`. Name every skipped function in the final report.
   - List the open candidates at any time with `bash "${CLAUDE_PLUGIN_ROOT}/cli/codemaster.sh" tournament --candidates`.
4. Libraries. For every `add` and `stale` line of the report, write the library summary as described in `${CLAUDE_PLUGIN_ROOT}/skills/codemaster/references/libraries.md`. Run `bash "${CLAUDE_PLUGIN_ROOT}/cli/codemaster.sh" libraries` to see the full list, and `bash "${CLAUDE_PLUGIN_ROOT}/cli/codemaster.sh" libraries --prune --index` after the files are written. It deletes the `remove` files and rebuilds the index.
5. Coverage. Run the project's tests with coverage and bring line coverage of the changed files with the roles `module` and `single-file-module` to 100% of the lines of functions, adding tests to their mirror test files. The command is, in this order:
   1. `coverageCommand` from `.codemaster.json` — it comes from the repository, so show the exact command to the user and run it only after they approve it in this session;
   2. the coverage command of the project's own test setup, as its manifest declares it: `npx vitest run --coverage` when `package.json` lists `vitest`, `npx jest --coverage` when it lists `jest`, `node --test --experimental-test-coverage` for other Node projects; `pytest --cov` (or `coverage run -m pytest`) for Python; `go test -cover ./...` for Go; `cargo llvm-cov` or `cargo tarpaulin` for Rust when installed; the JaCoCo task of Maven or Gradle for Java and Kotlin; `dotnet test --collect:"XPlat Code Coverage"` for C#; `phpunit --coverage-text` for PHP; SimpleCov through the test suite for Ruby; `gcov`/`llvm-cov` through the build for C and C++;
   3. when the project has no coverage tool, say so in the report instead of installing one.

   A line that cannot honestly be covered (a defensive branch for an impossible state) is named in the report. Do not write an empty test for it.
6. Run `finish --done`. It records the coverage confirmation for the current module files; any later edit to them reopens `coverage`.
7. Report: coverage of the changed modules, tournament winners and skipped functions, libraries added or removed, and every `rules.<id>` you wrote with its reason.
