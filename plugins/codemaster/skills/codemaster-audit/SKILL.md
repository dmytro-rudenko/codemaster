---
name: codemaster-audit
version: 0.5.0
description: Use when the user asks to audit or clean up existing code with codemaster. Runs check --all, fixes errors one entity per batch with a commit each, and stops when the user says so.
disable-model-invocation: true
---

# codemaster audit

Run over the existing code, not over the changes of the branch. The user starts it with `/codemaster:codemaster-audit [path]`; the hook never calls it.

Follow the `codemaster` skill (`codemaster:codemaster`) for the priority order (project rules, then dominant conventions, then codemaster defaults), for the rules while coding, and for the `rules.<id>` + `reason` escape when a finding contradicts a project rule. Every command is `bash "${CLAUDE_PLUGIN_ROOT}/cli/codemaster.sh" <subcommand>`, run from the project root.

## Steps

1. Run `bash "${CLAUDE_PLUGIN_ROOT}/cli/codemaster.sh" check --all`, or `bash "${CLAUDE_PLUGIN_ROOT}/cli/codemaster.sh" check <path>` when the user gave a path. Give the user a summary: the number of findings per rule-id and per entity folder.
2. Work in batches. One batch is one entity folder in a `modular` project, or one entity across all layers (`modules`, `consts`, `interfaces`, ...) in a `layered` project. In a batch:
   1. fix the `error` findings, in the same way as steps 1 and 2 of the `codemaster` skill (fix `warning` findings only when the change is small);
   2. run the project's tests and keep them green;
   3. run `finish --status`; the commit gate denies the commit while it lists open checks;
   4. skip each tournament candidate of the batch with `tournament --skip <file>#<name> --reason "audit: behaviour unchanged"`;
   5. run coverage for the modules of the batch, with the command order of step 5 of the `finish` skill;
   6. run `finish --done`;
   7. make one commit: `refactor(<entity>): codemaster audit`.
3. Do not run the function tournament: the functions did not change.
4. After each batch tell the user in a few lines what changed and propose the next batch. Stop when the user says stop or when no findings are left.
