---
branch: feat/check-fix
spec: docs/sdd/specs/2026-11-29-check-fix.md
plan: docs/sdd/plans/2026-11-29-check-fix.md
codex-mode: explore
status: in-progress
started: 2026-11-29
---

## Goal
codemaster: `check --fix` детерміновано виправляє `prefer-destructuring` (ast-grep `fix:`) і `file-name-suffix` (git mv + переписування відносних імпортів JS/TS; аліаси й динамічні імпорти — у звіт).
Готово, коли спека погоджена, план виконано, тести зелені.

## Now
1. Building: усі хвилі закриті, 154 тести зелені.
2. Нічого не блокує.
3. Далі: Finish — whole-branch review, fix wave, закриття журналу, gh pr ready.

## Timeline

### 2026-11-29
- 04:33 ✎ codex-mode: explore
- 04:33 ✎ Shaping: обрано варіант 2 — prefer-destructuring + file-name-suffix з переписуванням імпортів
- 04:36 ⏸ pause · exit · HEAD=1832a8c · dirty: .pasadena/
- 05:04 ▶ start · feat/check-fix @ 1832a8c
- 05:04 ✎ Рішення: --fix лише в CLI і скілах; хуки нічого не змінюють
- 05:05 ✎ Рішення: файл з неперепиcуваними посиланнями не перейменовується (skipped у звіті); стилі *.module.* — лише коли немає імпортів CSS Modules
- 05:12 ✎ Builder check: 7 питань, усі закрито як мої рішення (буквальний import() переписується, обчислений — відомий виняток; CSS-модуль блокують лише JS/TS-посилачі; поза git — пропуск; посилачі лише JS/TS/стилі; partial без _; JSON зі списками; N = входження)
- 05:12 ● 3b24e3c docs(spec): check --fix for prefer-destructuring and file-name-suffix
- 05:14 ▶ start · feat/check-fix @ 3b24e3c
- 05:17 ⏸ pause · exit · HEAD=3b24e3c · dirty: docs/sdd/plans/2026-11-29-check-fix.md
  ↳ 1. Shaping (sheldon): журнал створено, питання до користувача. 2. — 3. Далі: питання про те, де запускається --fix.
- 05:18 ✎ План погоджено: 5 задач у 3 хвилях
- 05:18 ● 68d44fc docs(plan): check --fix
- 05:22 ✎ Хвиля 0: тести check --fix; рев'ю: 9 знахідок, виправлено 1,2,3,5,6; 4 (self-check не читає bash) і 9 прийнято. Ruling: межа слова для входжень додана в спеку 3.3; другий раунд рев'ю пропущено — зміни лише посилили тести
- 05:22 ● e032cf2 test: acceptance tests for check --fix
- 05:22 ● d53456d chore(plan): wave 0 done
- 05:26 ✎ Хвиля 1: Task 1 (--fix, деструктуризація, звіт) і Task 2 (references.awk); 136/17/1, червоні лише Task 3/4. mutator не читає awk — references.awk покрито лише юніт-тестами
- 05:26 ● 9b12895 feat(check): --fix with prefer-destructuring and the fixes report
- 05:26 ● c522c1e feat(fix): classify references to a file by name
- 05:26 ● 480fa1d chore(plan): wave 1 done
- 05:32 ✎ Хвиля 2: перейменування і документація; mutator fix.sh: 1 реальний виживець вбито тестом, решта — невикористані статуси і недосяжні шляхи помилок
