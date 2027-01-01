# Physical macOS acceptance

Цей етап потрібен перед тим, як Ilum v1 можна буде вивести з Draft і розглядати merge у `main`.

GitHub Actions перевіряє компіляцію, regression/security tests, пакування, `Info.plist`, codesign і macOS-сумісність helper scripts. Але CI не може довести, що Ilum правильно працює саме на реальному Mac із локально встановленим Ollama, реальними security-scoped permissions та реальною поведінкою UI.

Додаткова перевірка довідника геодезиста описана в [GEODESY_NRW.md](GEODESY_NRW.md#перевірка-на-реальному-mac): офлайн-вікно, пошук DE/UA, джерела в чаті та розмежування юрисдикцій. Ці нові пункти поки виконуються вручну окремо від guided runner.

## Один рекомендований запуск

На Mac, у чистому checkout поточного `integration/ilum-v1`:

```bash
bash Scripts/acceptance.sh --guided
```

Перед запуском закрий усі вже відкриті процеси Ilum. Runner навмисно відмовляється вважати launch smoke успішним, якщо `IlumMac` уже працював до перевірки: інакше старий процес міг би дати хибний PASS новому bundle.

Runner автоматично створює окремий тестовий UUID, застосовує його до обох запусків (source і packaged) та друкує команду для перезапуску з тим самим профілем. Перевір `TEST PROFILE` у заголовку перед вводом даних. Використовуй лише синтетичні файли та питання. Для продовження попереднього тесту явно передай його `ILUM_ACCEPTANCE_PROFILE` UUID.

Runner:

1. фіксує exact Git SHA, macOS та архітектуру машини;
2. перевіряє, що checkout чистий;
3. запускає `Scripts/doctor.sh --chat` і робить реальний запит до локальної chat-моделі;
4. запускає `Scripts/run.sh`, чекає появи нового процесу `IlumMac`, а потім завершує тільки цей source-launch smoke;
5. збирає release `Ilum.app`;
6. перевіряє executable, `Info.plist` та ad-hoc codesign;
7. запускає packaged app і перевіряє появу свіжого процесу;
8. проводить через ручні acceptance-пункти для chat, multilingual context, restart, Stop, Personal Memory, file permissions, окремих restart→approve та restart→deny сценаріїв, grounded-context recovery, PDF/RAG, citations, sparse fallback, Knowledge deletion та model failure;
9. створює Markdown-звіт у `dist/acceptance/`.

`dist/` ігнорується Git, тому acceptance report не потрапляє в репозиторій випадково.

## Інші режими

Лише автоматичні локальні перевірки, без запуску UI:

```bash
bash Scripts/acceptance.sh --auto-only
```

Автоматичні перевірки + checklist-файл, але без запуску source або packaged `Ilum.app`:

```bash
bash Scripts/acceptance.sh --no-launch
```

## Видимий sparse fallback

Ilum показує поточний retrieval mode в header:

- `Knowledge retrieval: awaiting search` — runtime щойно перебудовано; доступність dense retrieval ще не перевірена поточним пошуком;
- `Knowledge retrieval: hybrid` — dense + sparse retrieval доступні;
- `Knowledge retrieval: sparse fallback` — dense query embedding зламався/недоступний, але Knowledge продовжує працювати через sparse retrieval;
- `Knowledge retrieval: sparse` — runtime працює без dense layer;
- `Knowledge retrieval: unavailable` — Knowledge недоступний.

Безпечний physical test fallback не потребує зміни постійної конфігурації. Закрий Ilum, встанови `profile` у UUID поточного ізольованого тесту та запусти окремий процес із недоступним embedding endpoint:

```bash
ILUM_ACCEPTANCE_PROFILE="$profile" ILUM_OLLAMA_EMBED_URL=http://127.0.0.1:1/api/embed bash Scripts/run.sh
```

Постав питання до вже індексованого PDF. Очікування: header переходить у `Knowledge retrieval: sparse fallback`, але sparse evidence і валідні `[K#]` citations залишаються працездатними. Після тесту закрий цей процес і віднови первинну конфігурацію моделі з тим самим тестовим UUID.

## Безпечний test model failure

Для перевірки, що Ilum не вигадує fallback-відповідь при відмові chat server, можна тимчасово запустити:

```bash
ILUM_ACCEPTANCE_PROFILE="$profile" \
ILUM_MODEL_URL=http://127.0.0.1:1/v1/chat/completions \
ILUM_MODEL=acceptance-invalid \
bash Scripts/run.sh
```

Надішли нешкідливий prompt. Очікування: видима runtime/model помилка і відсутність вигаданої assistant-відповіді. Ці environment overrides діють лише для цього процесу.

## Durable permission acceptance

Approval і denial — це два окремі release-сценарії, а не один пункт «approve or deny».

### Restart → approve

1. виклич permission card;
2. закрий Ilum до рішення;
3. relaunch;
4. переконайся, що відновився той самий pending action без дублювання user message;
5. approve;
6. переконайся, що tool виконався один раз і turn продовжився.

### Restart → deny

1. створи новий permission-gated turn;
2. закрий Ilum до рішення;
3. relaunch;
4. deny;
5. переконайся, що tool side effect/read не виконався;
6. turn повинен продовжитися з durable denial event.

Для turn, який одночасно використовує Knowledge, після restart continuation має використовувати **оригінальний grounded-context snapshot**, а не непомітно робити новий retrieval. Це додатково покривається автоматичними Core regression tests для approve і deny path.

## Як трактувати результат

- `PASS` — усі автоматичні перевірки пройшли і в `--guided` режимі всі physical checkpoints були підтверджені людиною.
- `FAIL` — є хоча б одна автоматична або ручна помилка.
- `INCOMPLETE` — автоматична частина може бути зеленою, але physical checklist ще не завершений.

Runner навмисно **не** ставить автоматичний PASS для речей, які можна перевірити лише очима/взаємодією з реальною програмою. Це стосується, наприклад, мовної якості відповіді, правильності restored permission card та фактичної відповідності citation потрібному PDF-фрагменту.

## Приватність звіту

Acceptance report може містити:

- версію macOS;
- архітектуру Mac;
- Git SHA;
- назву локальної моделі;
- локальний model endpoint;
- короткий smoke-response моделі;
- результати build/signature/launch checks.

Runner навмисно не експортує Personal Memory DB, Knowledge DB, вміст вибраних файлів або authentication secrets.

## Release правило

Навіть `Overall: PASS` не робить merge автоматичним. Перед зміною PR #1 з Draft потрібно:

1. звірити SHA у report із поточним head PR #1;
2. переконатися, що exact SHA має зелений Linux Core, macOS Core та IlumMac CI;
3. переконатися, що `Ilum-macOS` artifact існує для того самого SHA;
4. переглянути report на physical failures/skips;
5. переконатися, що Issue #2 відповідає продемонстрованій поведінці;
6. лише після цього закривати Issue #2 та переводити PR у Ready for review.

## Streaming and response modes

On a build containing native Ollama streaming, use the default endpoint or explicitly set `ILUM_MODEL_URL=http://127.0.0.1:11434/api/chat`. An old explicit `/v1/chat/completions` export selects buffered compatibility mode.

- Compare the same short prompt in Fast and Thinking; record model/Ollama version, Mac/RAM, cold/warm state, time to first visible text, and total duration. No universal latency target is claimed before measuring this setup.
- Check that the user message appears before the answer and text grows during generation. Reasoning activity may appear before answer text.
- Stop before the first token, during text, and during the model continuation after both Allow and Deny. Verify that partial answers disappear and a subsequent send works.
- A completed authorized tool action remains in history if its following generation is cancelled. Stop does not undo that action.
- Interrupt Ollama mid-stream and test a small output limit: show an explicit error, retain the user turn, and do not save a partial assistant answer or execute a partial tool call.
- Restart with pending approval, then approve/deny: the original action/context must resume once. Check citations only appear as trusted sources after the final answer validates.

## Model choice and measured performance

- Install at least two chat/tool-capable models outside Ilum. Refresh models, select each, and verify the displayed model actually changes and the preference survives restart. Compare the same prompt in fresh chats, both first and repeat requests.
- Confirm explicit `ILUM_MODEL` overrides the saved choice. Remove that environment setting before testing the picker. Removing a saved model must show an automatic fallback, not a stale selection.
- During generation, indexing and a pending permission decision, model switching/refresh must be disabled. Model changes must not bypass or discard pending authorization.
- Expand/copy the performance report. Check that elapsed, first text, load, prompt and generation times are plausible for the observed request. Server values can be absent; absent values must not display as zero.
- Cancel a request and interrupt Ollama. Reports must say Cancelled/Failed. Repeat with a tool continuation and verify the new timing excludes time spent waiting for the permission decision.
- Compare useful answer quality and successful tool calls alongside speed. A smaller file is not proof that the model is suitable for every task.


## Long chat and incremental history checks

- Keep an existing chat/database when installing this build; no new schema migration is required.
- Open a long conversation, send another message, quit and reopen. Check ordering,
  old text, the new question/answer, and the conversation title; no duplicates.
- Stop a streaming response, reopen the chat and continue. The question remains;
  an unfinished assistant response must not appear as a completed answer.
- Repeat the existing allow/deny/restart permission scenarios in a long chat.
- With enough history to exceed the configured context budget, check the visible
  omitted-message notice. Older messages remain in the saved chat; they are not
  automatically summarized or remembered by the model in this change.
- An oversized active request/tool turn must fail explicitly, not answer a different
  question because the user's request was removed.
- Compare elapsed/first-text diagnostics on the same model with short and long chats.
  Delta writes reduce database mutations, but reading/comparing a snapshot and context
  packing remain linear in history size. No target-Mac speedup is claimed by CI.

## Isolated acceptance profile (developer opt-in)

For a machine that already has Ilum data, choose a new UUID and pass `ILUM_ACCEPTANCE_PROFILE` to the application process. The test profile stores databases and registered file bookmarks under `~/Library/Application Support/IlumAcceptance/<uuid>` and uses a separate preferences suite. The normal `Ilum` directory and Ilum-owned preferences are not migrated into that profile. Because this test still uses the real app bundle identity, macOS may persist ordinary system-managed window geometry or recent open-panel location in its usual preferences domain; that is not an Ilum data-profile migration. The separate suite is for application-owned state. A malformed UUID, symlink, or unmarked existing profile fails closed. Use the same UUID for restart checks; use only synthetic documents and conversations.

```bash
profile="$(uuidgen)"
ILUM_ACCEPTANCE_PROFILE="$profile" dist/Ilum.app/Contents/MacOS/IlumMac
```

Confirm the header says `Ilum — TEST PROFILE` before entering test data. Keep the UUID for the complete acceptance session. This opt-in profile does not make a local inspection equivalent to a full guided release PASS; launch and observe the exact proposed release build and complete the physical checklist.
