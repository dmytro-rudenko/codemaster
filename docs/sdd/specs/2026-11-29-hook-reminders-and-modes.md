# Межа коміту, перевірка після правки і відкриті знахідки на старті сесії — design

**Date:** 2026-11-29
**Status:** agreed
**Розширює:** `docs/sdd/specs/2026-11-27-codemaster.md` (хук `Stop`, хук `SessionStart`, крок скіла «After the Stop hook»)

## 1. Problem

1. **Знахідки губляться.** Хук `Stop` блокує один раз і записує хеші перевірених файлів у `<git-path codemaster>/checked-files.json`. Якщо Claude не виправив помилку, наступний `Stop` для того самого хешу мовчить, і помилка більше ніде не з'являється. Відтворено 2026-11-29: файл із 4 `error` після першого блоку — другий `Stop` без виводу. Так задумано тестом `test_stop_hook_active_records_the_state_without_blocking` (`tests/hook.test.sh:40`), але наслідок — `error` доживають до коміту.
2. **`Stop` перебиває роботу важкими кроками.** Після кожної відповіді зі зміненим кодом хук вимагає весь процес скіла: виправлення, турнір функцій, дайджест бібліотек, 100 % покриття. Посеред багатокрокової задачі функція ще недописана, а хук уже просить турнір і покриття. Це дорого за токенами й часом і не прив'язано до природної межі роботи.
3. **Зворотний зв'язок запізнюється.** Перевірка одного файлу триває ~0,25 с (`check --all` на тестовому проєкті: 0,245 с), але Claude бачить знахідки лише в кінці відповіді, коли вже накопичено кілька правок.

## 2. Constraint that shapes the solution

- **Межа роботи — коміт Claude.** Природна точка, де код має бути готовим, — `git commit`. Claude Code дає хук `PreToolUse`, який може відмовити виклику `Bash` з причиною (`hookSpecificOutput.permissionDecision: "deny"`, `permissionDecisionReason`), і Claude бачить причину. Справжній git-хук `pre-commit` відкинуто: він пише в `.git/hooks` чужого репозиторію, конфліктує з husky і lefthook, і його вивід не повертається до Claude як причина. Фільтр `if: "Bash(git commit*)"` у `hooks.json` відкинуто: він не ловить `cd x && git commit`.
- **Покриття не перевірити детерміновано.** Його рахує скіл, запускаючи тести проєкту. Тому межа коміту довіряє записаному підтвердженню (`finish --done`), прив'язаному до хешу файлів, а не запускає тести сама.
- **Хуки ніколи не ламають сесію** (spec 1): кожна внутрішня помилка — один рядок у stderr, код виходу 0, а для межі коміту — пропуск коміту.
- **`additionalContext` з `PostToolUse` Claude отримує як system reminder.** Документація Claude Code радить писати його фактичними реченнями: наказовий тон може спрацювати як захист від prompt injection.
- **Паралельні хвилі wolowitz** працюють у різних worktree. `git rev-parse --git-path codemaster` дає окрему теку для кожного worktree, тож стан не спільний.

## 3. Solution

Що прибирається: турнір, дайджест бібліотек і покриття більше не запускаються з `Stop`; лічильника повторних блоків немає, бо невиправлені `error` ловить межа коміту.

### 3.1. `Stop` — лише `check`

`cm_hook_stop` (`plugins/codemaster/lib/hook.sh`) лишає: вибір змінених файлів, порівняння хешів з `checked-files.json`, `stop_hook_active`, ліміт 200 файлів, перший скан профілю, `check`. Прибирає виклики `cm_find_candidates` і `cm_library_summary`.

- Блокує, коли є знахідки (`error` або `warning`) або надруковано профіль. Без знахідок — мовчить.
- Перший рядок причини: `Run the codemaster skill (codemaster:codemaster) for this branch: fix the findings now. The tournament, coverage and the library digest run before git commit (/codemaster:finish).`
- Після `check` записує `<git-path codemaster>/open-findings.json` (3.6).
- Гілка `stop_hook_active: true` тепер теж запускає `check` (≈0,25 с на файл) і оновлює `open-findings.json`, але, як і досі, не блокує і не друкує нічого; потім записує хеші. Без цього частково виправлений файл випадав би з лічильника `SessionStart`. *(Моє рішення.)*
- Коли `commitGate: false`, друге речення першого рядка — `Run /codemaster:finish for the tournament, coverage and the library digest.` *(Моє рішення.)*
- Зміна лише `package.json`, як і зараз, запускає `Stop`: `check` перевіряє правило `simple-package`. Блок буде лише тоді, коли є знахідка `simple-package`; нові бібліотеки без опису `Stop` більше не блокують (їх ловить межа коміту, 3.3).

### 3.2. `PostToolUse` на `Write|Edit|MultiEdit` — перевірка одного файлу

Новий вхід `hook-post-tool-use` (`cm_hook_entry`), реєстрація в `hooks/hooks.json` з `matcher: "Write|Edit|MultiEdit"`, `timeout: 30`, скрипт `hooks/post-tool-use.sh`.

- Вхід: `cwd`, `tool_input.file_path` (абсолютний або відносний до `cwd`). Шлях приводиться до відносного від кореня проєкту.
- Мовчить, коли: `hook` або `editCheck` — `false`; поза git; файл поза проєктом, видалений, не код з `languages` (`cm_select_sources`) або підпадає під `exclude`; ast-grep не встановлено (хук його не завантажує — це робить `Stop`).
- Інакше запускає `cm_run_checks` для цього одного файлу. Без знахідок — без виводу. Зі знахідками друкує один JSON-об'єкт:

  ```json
  {"hookSpecificOutput": {"hookEventName": "PostToolUse", "additionalContext": "codemaster found 2 errors, 1 warnings in src/user/user.service.ts:\nerror max-params src/user/user.service.ts:3 function createUser has 6 parameters (max 5)\n..."}}
  ```

  Перший рядок — `codemaster found <E> errors, <W> warnings in <path>:`, далі до 10 рядків знахідок у форматі `check`, далі `… and <N> more`, якщо їх більше. Наказових речень немає.
- Ніколи не повертає `decision: block`. Стан не пише: `Stop` перевірить файл знову, бо його хеш змінився.

### 3.3. `PreToolUse` на `Bash` — межа коміту

Новий вхід `hook-pre-tool-use`, `matcher: "Bash"`, `timeout: 300`, скрипт `hooks/pre-tool-use.sh`.

**Розпізнавання коміту** (`cm_commit_directory`, `lib/gate.sh`). `tool_input.command` ділиться на сегменти по `&&`, `||`, `;`, `|` і переносу рядка. Сегмент — коміт, коли після необов'язкових присвоєнь `NAME=value` його перше слово `git`, далі нуль або більше глобальних опцій (`-C <dir>`, `-c <name=value>`, `--no-pager`, `--git-dir=<path>`, `--work-tree=<path>`, інші слова на `-`), далі слово `commit`. Підкоманда в лапках (`echo "git commit"`) не розпізнається, бо перше слово сегмента не `git`. Каталог коміту: `cwd` з входу хука; кожен `cd <dir>` у попередніх сегментах і `-C <dir>` у самому сегменті застосовуються по черзі. Не розпізнано коміт — вихід 0 без виводу.

**Пропуск без перевірки**: `hook` або `commitGate` — `false`; поза git; триває merge, rebase, cherry-pick або revert (`git rev-parse --git-path` для `MERGE_HEAD`, `rebase-merge`, `rebase-apply`, `CHERRY_PICK_HEAD`, `REVERT_HEAD` існує); будь-яка внутрішня помилка.

**Перевірки** (`cm_finish_status`, спільні з `finish --status`, 3.4), усі на файлах, змінених на гілці (`cm_changed_paths`), без ліміту 200:

| id | Відкрито, коли | Рядок статусу |
|---|---|---|
| `errors` | `check` дає хоча б один `error` | `errors <N>: <перші 10 рядків error>` |
| `tournament` | `tournament --candidates` не порожній | `tournament <N> candidates` |
| `libraries` | дайджест має рядки `add`, `stale` або `remove` для пакетів, оголошених у `package.json`, що змінені на гілці, або зниклих з такого `package.json` (коли `libraryDigest: true`); старі пакети незмінених маніфестів коміт не блокують | `libraries <N> to write or prune` |
| `coverage` | хеш покриття (3.5) не збігається з `finish-done.json` | `coverage not confirmed for the current module files` |

Коли все закрито — вихід 0 без виводу. Інакше:

```json
{"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny", "permissionDecisionReason": "codemaster: git commit is blocked. Run the codemaster:finish skill (/codemaster:finish).\nerrors 2: ...\ncoverage not confirmed for the current module files"}}
```

Рядки статусу йдуть у порядку таблиці. Обмеження `libraries` змінними маніфестами — щоб проєкт із 40 залежностями без дайджесту не застряг на першому коміті; повний список, як і раніше, дає `libraries`. *(Моє рішення.)* `warning` коміт не блокують. `error`, вимкнений через `rules.<id>: "off"` або понижений до `warning`, не блокує — механізм уже є.

### 3.4. CLI `finish`

`bash "${CLAUDE_PLUGIN_ROOT}/cli/codemaster.sh" finish --status | --done` (новий `lib/finish.sh`, `finish` додається до `cm_main` і `cm_usage`).

- `finish` без аргументів працює як `finish --status`. *(Моє рішення.)*
- `finish --status`: друкує рядки статусу таблиці 3.3 для відкритих перевірок, останній рядок `finish: <K> open` або `finish: clean`. Код виходу 1, коли щось відкрито, 0 — коли все чисто, 2 — неправильні аргументи.
- `finish --done`: коли `errors`, `tournament` і `libraries` закриті, записує `<git-path codemaster>/finish-done.json` = `{"coverageHash": "<хеш 3.5>"}`, друкує `finish: coverage confirmed` і виходить з 0. Інакше нічого не пише, друкує відкриті рядки і виходить з 1.

### 3.5. Хеш покриття

Файли: змінені на гілці файли коду з ролями `module` і `single-file-module`, які мають хоча б одну функцію (те саме визначення, що й `test-mirror`). Хеш — `git hash-object --stdin` від відсортованих рядків `<path>\t<git hash-object файлу>`. Порожній набір дає хеш порожнього рядка; перевірка `coverage` тоді закрита без `finish-done.json`. Будь-яка правка такого файлу змінює хеш і знову відкриває `coverage`.

### 3.6. `open-findings.json` і `SessionStart`

`Stop` після `check` записує `<git-path codemaster>/open-findings.json`: `{"configHash": "<хеш>", "files": {"<path>": {"hash": "<git hash-object>", "errors": <N>}}}` для перевірених файлів з `errors > 0`. `configHash` — `git hash-object` вмісту `.codemaster.json` і `.codemaster.local.json` (відсутній файл — порожній рядок). Коли `configHash` не збігається з поточним (наприклад, записано `rules.<id>`), `SessionStart` вважає файл застарілим і рядка не друкує; наступний `Stop` перепише файл з новим хешем. *(Моє рішення.)* Записи файлів, перевірених зараз без `error`, видаляються; записи інших файлів лишаються.

`cm_session_start` додає, коли сума `errors` записів, чий поточний хеш збігається з записаним, більша за 0, рядок:

`codemaster: <N> open errors in <F> files on this branch; git commit is blocked until they are fixed.`

`SessionStart` нічого не перевіряє наново.

### 3.7. Скіли

- **`codemaster:codemaster`**: розділ «After the Stop hook» лишає кроки 1 (прочитати звіт і правила проєкту), 2 (виправити `error`, дрібні `warning`), 6 (`check` ще раз) і звіт. Кроки 3 (турнір), 4 (бібліотеки) і 5 (покриття) переносяться в новий скіл. Новий розділ «Before git commit» одним реченням відсилає до `codemaster:finish`.
- **Новий `codemaster:finish`** (`skills/finish/SKILL.md`, `name: finish`, без `disable-model-invocation`: користувач викликає його вручну як `/codemaster:finish`, а модель — сама, коли межа коміту відмовила; «ручний запуск» з діалогу — це можливість запустити його будь-коли, а не заборона для моделі, бо інакше відмова коміту не мала б виходу без людини): `finish --status`; кроки турніру, бібліотек і покриття в тому вигляді, як вони зараз у скілі `codemaster`; `finish --done`; звіт (покриття змінених модулів, переможці й пропущені функції турніру, бібліотеки, записані `rules.<id>`).

### 3.8. Конфігурація

Нові поля в `lib/defaults.json` і таблиці `references/rules.md`:

| Field | Type | Default |
|---|---|---|
| `commitGate` | boolean | `true` |
| `editCheck` | boolean | `true` |

`hook: false` вимикає всі чотири хуки, як і досі. Поле неправильного типу дає `warning config <field>: expected boolean` (механізм `config.awk`).

### 3.9. Стан

Усі файли стану — у `<git-path codemaster>`: `checked-files.json`, `deferred-files.json` (як зараз), `open-findings.json`, `finish-done.json`. Запис — у тимчасовий файл у тій самій теці, потім `mv`, тож обрив посередині не лишає зіпсованого файлу, а повторний запуск дає той самий стан. Нечитабельний файл стану вважається порожнім.

### 3.10. Документація і версія

`README.md` (розділи про хуки, команди CLI, скіли), `plugin.json` `description` (хук `Stop` більше не запускає турнір і дайджест), версія `0.5.0` у `plugin.json`, `.claude-plugin/marketplace.json` (`plugins/0/version` і `description`), `cli/codemaster.sh` (`CM_VERSION`) і `version` обох наявних скілів та нового `finish`; `tests/manifest.test.sh` оновлюється під `0.5.0` і перевіряє фронтматтер `skills/finish/SKILL.md`.

### Public interface

| Інтерфейс | Значення | Фраза, на якій стоїть | Інше прочитання |
|---|---|---|---|
| Слеш-команда | `/codemaster:finish` (тека `skills/finish/`, `name: finish`) | «новий скіл `/codemaster:finish`» | `/codemaster:codemaster-finish` (тека `skills/codemaster-finish/`) за зразком `codemaster-audit` — відкинуто, бо формулювання користувача називає саме `/codemaster:finish` |
| CLI | `finish --status`, `finish --done` | «`finish --status`… `finish --done`» з погодженого дизайну | — |
| Хук-входи | `hook-pre-tool-use`, `hook-post-tool-use` | за зразком `hook-stop`, `hook-session-start` | — |
| Поля конфігу | `commitGate`, `editCheck` | «режими fast/full»: користувач вибрав варіант «межа коміту + ручний `/codemaster:finish`», а не варіант «перемикач `mode` у `.codemaster.json`» | один `mode: "fast"\|"full"`, де `full` повертає старий `Stop`, — відкинуто: користувач обрав інший варіант |
| Файли стану | `open-findings.json`, `finish-done.json` | погоджений дизайн | — |

## 4. Out of scope

Кожен пункт — окремий цикл, у такому порядку: правило layered `single-file-module` і список скорочень; автофікси через ast-grep `fix:`; `check --baseline` і вивід SARIF; дайджест бібліотек для pip, go, cargo; турнір із кейсами з тестів проєкту і нові ваги.

Також поза обсягом: коміти, які людина робить у терміналі (межа ловить лише виклик `Bash` у Claude Code); повторне блокування `Stop`.

## 5. Trade-offs accepted

- Коміт із терміналу проходить без перевірок. Ціна відмови від git-хука `pre-commit`; натомість плагін не чіпає `.git/hooks` і працює з husky.
- Кожна правка module-файлу після `finish --done` вимагає нового `/codemaster:finish` перед комітом. Ціна гарантії покриття.
- Межа коміту на великій гілці перевіряє всі змінені файли, без ліміту 200, тож коміт може чекати кілька секунд.
- Хтось, хто звик до турніру на кожному `Stop`, тепер отримає його лише перед комітом.

## 6. Verification

`bash tests/run.sh` — зелений, разом з новими тестами:

- `tests/hook.test.sh`: зміна з порушенням → `Stop` блокує з новим першим рядком; у причині немає `Tournament candidates` і `Libraries:`; зміна лише `package.json` з `axios` → блок із `simple-package`; зміна `package.json` без нових пакетів-порушників → без виводу; після блоку `open-findings.json` містить файл з `errors`.
- `tests/session.test.sh`: `open-findings.json` з двома файлами, один з яких змінено після запису → рядок рахує лише незмінений; порожній стан → рядка немає; змінений `.codemaster.json` після запису → рядка немає.
- `tests/hook.test.sh`: `Stop` з `stop_hook_active: true` після часткового виправлення → `open-findings.json` має нову кількість `errors` і поточний хеш файлу, вивід порожній.
- `tests/edit-hook.test.sh`: `Edit` файлу з `max-params` → валідний JSON з `hookEventName: "PostToolUse"` і `additionalContext`, що починається з `codemaster found`; ніде немає `"decision"`; чистий файл, файл `.md`, файл з `exclude`, `editCheck: false` → без виводу; 15 знахідок → 10 рядків і `… and 5 more`; відносний і абсолютний `file_path` дають той самий результат.
- `tests/gate.test.sh`:
  - кожна з чотирьох перевірок окремо відкрита → `permissionDecision: "deny"`, причина містить її рядок статусу;
  - усе закрито (виправлено, `tournament --done`, бібліотеки записані, `finish --done`) → без виводу;
  - правка module-файлу після `finish --done` → `coverage` знову відкрита;
  - команди, що є комітом: `git commit -m x`, `cd sub && git commit -am x`, `git -C sub commit`, `GIT_AUTHOR_NAME=a git commit`, `git --no-pager commit`;
  - команди, що не є комітом: `git status`, `echo "git commit"`, `git log --grep commit`, `git commit-tree`;
  - під час merge (є `MERGE_HEAD`) → без виводу; `commitGate: false` → без виводу; поза git → без виводу; код виходу завжди 0.
- `tests/gate.test.sh`: новий пакет у незміненому `package.json` (закомічений до гілки) → `libraries` закрита; новий пакет у `package.json`, зміненому на гілці → відкрита.
- `tests/finish.test.sh`: `finish` без аргументів = `finish --status`; `finish --status` друкує відкриті рядки і `finish: <K> open`, код 1; чистий стан → `finish: clean`, код 0; `finish --done` при відкритих `errors` → код 1, файл не записано; невідомий аргумент → код 2.
- `bash plugins/codemaster/cli/codemaster.sh version` друкує `codemaster 0.5.0`.
- `hooks/hooks.json` має чотири події: `Stop`, `SessionStart`, `PreToolUse` з `matcher: "Bash"`, `PostToolUse` з `matcher: "Write|Edit|MultiEdit"`.
- Останнім: `bash plugins/codemaster/cli/codemaster.sh check --all` у корені репозиторію не дає нових `error` у `plugins/codemaster/lib` (власний `.codemaster.json` репозиторію).
