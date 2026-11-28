---
branch: feat/hook-reminders-and-modes
spec: docs/sdd/specs/2026-11-29-hook-reminders-and-modes.md
plan: -
codex-mode: explore
status: in-progress
started: 2026-11-29
---

## Goal
codemaster: хук не губить невиправлені знахідки (повторне блокування з лімітом, зведення на SessionStart) і має режими fast/full з перевіркою файлу на PostToolUse.
Готово, коли спека погоджена, план виконано, тести зелені.

## Now
1. Shaping завершено: спека написана, builder check пройдено, draft PR відкрито.
2. Чекаємо, що користувач перечитає спеку.
3. Далі: після схвалення — leonard (план) за docs/sdd/specs/2026-11-29-hook-reminders-and-modes.md.

## Timeline

### 2026-11-29
- 01:18 ✎ codex-mode: explore
- 01:18 ✎ Shaping: обсяг — пункти 1 (повторне нагадування) і 4 (fast/full + PostToolUse) разом
- 01:20 ✎ Рішення: важка частина (турнір, coverage, бібліотеки) — на PreToolUse перед git commit + ручний /codemaster:finish; на Stop лише швидкий check
- 01:20 ✎ Рішення: невиправлені error блокують git commit (або rules.<id>+reason); Stop нагадує раз; SessionStart — рядок з кількістю відкритих error; без лічильника повторів
- 01:23 ✎ Рішення: PostToolUse (Edit/Write) — лише additionalContext, без блокування, до ~10 рядків. Перевірено документацію хуків: PreToolUse deny через hookSpecificOutput.permissionDecision, PostToolUse additionalContext — фактичні формулювання
- 01:24 ✎ Рішення: коміт вимагає підтвердження покриття — finish --done записує хеш змінених module/single-file-module файлів
- 01:24 ⏸ pause · exit · HEAD=1832a8c · dirty: .pasadena/
- 01:27 ▶ start · feat/hook-reminders-and-modes @ 1832a8c
- 01:33 ✎ Builder check: 5 питань, усі закрито в спеці як мої рішення (finish викликає і модель; libraries лише для змінених маніфестів; stop_hook_active теж оновлює open-findings; configHash; finish без аргументів = --status); питань до користувача немає
- 01:33 ● 20d4cfe docs(spec): commit gate, edit check and open findings at session start
- 01:33 ✎ Спеку закомічено, draft PR #10 відкрито
