# Ilum v1 architecture

## Product boundary

Ilum is a local-first macOS AI runtime. The model is not the application security boundary. It can produce text or propose one typed tool call; durable state, permissions, file authority, retrieval, concurrency, and side effects are controlled by code-owned runtimes.

## Runtime flow

```text
User
  -> IlumMac
  -> AgentRuntime
       -> acquire conversation run lease
       -> persist user turn (SQLite)
       -> retrieve immutable grounded-context snapshot
       -> ContextBudgetManager
       -> OllamaChatProvider / OpenAICompatibleProvider
            -> final answer
            OR typed ToolCall
       -> ToolRuntime
            -> PermissionEngine
            -> approved Tool only
       -> validate [K#] citations
       -> persist assistant/tool result (SQLite)
       -> release conversation run lease
```

A grounded-context snapshot is created once for a user turn and reused across tool/permission pauses. If a permission-gated turn is interrupted by app termination, Ilum persists that exact evidence snapshot with the pending ToolCall and resumes from it after restart instead of running retrieval again.

## Streaming and model modes

The macOS default uses Ollama native `/api/chat` with NDJSON streaming. The URLSession data delegate works on macOS and Linux and closes the task/session on cancellation or completion. Parsing accepts fragmented UTF-8 and multiple frames per network read, requires a terminal `done`, and caps a frame at 1 MiB and a response at 8 MiB. HTTP failures, malformed/incomplete streams, and reported output truncation are explicit errors. A complete native tool call is checked against the registered wire name and object arguments before being returned to ToolRuntime.

Progress callbacks are scoped to each send/approve/deny invocation. They expose text deltas and a thinking activity signal, not reasoning text. Preview text is transient UI state; citations and durable assistant history are produced only after completion. A cancellation check after provider return also protects against a provider ignoring cancellation. Completed authorized tool results remain durable when subsequent generation is cancelled.

Native tool-call assistant content/thinking is retained as optional provider context in ToolCall and ToolHistoryEvent so a resumed tool turn can reconstruct the native assistant/tool exchange after restart. Old payloads decode without these optional fields. This context does not grant authority and is not duplicated into the tool-result message. Ordinary final-answer reasoning is not persisted.

Fast sends `think: false`; Thinking sends `true`; Model default omits it. Some builds always reason (Ollama's `qwen3:4b` tag is one): with `think: false` Ollama returns their reasoning as answer text. Discovery detects them from `/api/show` (`thinking.values`, otherwise a template that opens `<think>` without reading the setting), always sends `true` so reasoning stays separate, and shows that Fast is unavailable. GPT-OSS uses `low`/`high`. Custom OpenAI-compatible endpoints retain their buffered protocol. There is no automatic protocol fallback or replay on a failed stream.

## Model choice and performance diagnostics

Model choice is explicit environment configuration, then an installed saved selection for the exact endpoint, then a deterministic smaller-known-file-size heuristic. Invalid/missing sizes are not treated as free models. Model names only break size ties. `/api/show` must confirm both `completion` and `tools` before a model appears in automatic/picker candidates. Metadata is probed with at most three concurrent five-second requests; unverified candidates are skipped, and an all-failed discovery is explicit. `ILUM_MODEL` bypasses discovery. Discovery is not repeated per user turn. The UI can refresh the catalog while idle and rebuilds the runtime only outside generation, indexing and permission decisions.

Native terminal frames supply optional Ollama statistics in nanoseconds. They are decoded independently of the answer protocol, converted to seconds, and validated before use. Monotonic client timing records each completed model request and first content delta; thinking-only chunks do not count as visible text. Buffered OpenAI-compatible calls supply client elapsed time without pretending to stream or have server statistics.

The macOS report is scoped to a single send or permission continuation. It records completed model calls, elapsed operation time, first visible text, and an explicit completed/permission/cancelled/failed state. Rates across calls are weighted by generation duration and shown only when all recorded calls provide the necessary statistics. Reports are transient and can be copied locally; prompts, retrieved text and reasoning are not included. They diagnose the actual machine; CI fixture times are not local-LLM performance claims.

## Runtime concurrency

Swift actors are reentrant at `await`, so actor isolation alone is not a conversation-transaction boundary. `AgentRuntime` therefore owns an explicit conversation-scoped run lease.

- Only one active agent turn or permission continuation may mutate a given conversation at a time.
- A second send to the same conversation fails before it can persist another user message.
- Different conversations may execute concurrently; Ilum does not serialize the entire runtime globally.
- Approval/denial keeps the conversation lease across tool execution, transactional pending-record resolution, and the model continuation. Deleting the durable pending row therefore cannot open a race window for a new send before the paused turn finishes.
- A pending permission ID also has a resolution guard so duplicate approve/deny requests cannot resolve the same transaction concurrently.

`RuntimePhase` and `lastError` remain runtime-level diagnostics rather than per-conversation telemetry. Current `IlumMac` presents one interactive generation at a time; a future multi-client UI should introduce per-run observability without weakening the conversation lease.

## Trust boundaries

### Model

Untrusted decision component. It has no direct file handle, SQLite connection, permission grant, vector index, or arbitrary process execution capability.

### ToolRuntime

The only execution route for model-proposed actions. Unknown tool name/version fails closed. Tool input is decoded against typed Codable models and advertised JSON schemas.

For a restored pending action, `ToolRuntime` recomputes the permission request from the currently registered tool and the persisted ToolCall. Serialized permission reason/display text is not treated as authority. The restored action fails closed if the persisted capability/resource identity does not match the live tool request.

### PermissionEngine

Permission identity has two deliberately different scopes:

- **Session read grants** are scoped to `capability + exact resource`. They are allowed only for read-only capabilities and may authorize later matching reads during that application session.
- **One-shot grants** are scoped to `capability + exact resource + concrete execution ID`. `ToolRuntime` uses the internal persisted `ToolCall.id` as that execution ID. A one-shot approval for call A therefore cannot be consumed by concurrent call B even if both calls request the same file or app-data resource.

Chat prose cannot create a grant. A one-shot grant is consumed only by its matching concrete execution. Distinct approved one-shot calls on the same resource can coexist without replacing each other. Writes and other side effects always resolve to one-shot authority and require a fresh user decision for every concrete ToolCall.

The user-facing `PermissionRequest.id` is presentation/audit identity, not execution authority. This distinction is required because a restored permission request is recomputed after restart and may receive a fresh request UUID while the durable `ToolCall.id` remains stable.

### User files

macOS `NSOpenPanel` selection is registered by `SecurityScopedFileCatalog`. The model receives an opaque `UserFileResourceID`, never authority to invent a filesystem path. Security-scoped bookmark data remains platform-side.

### Knowledge

PDFKit extracts text only from already registered file resources. Knowledge chunks preserve document, source resource, ordinal, and page provenance. Retrieved source text is serialized as explicitly untrusted evidence.

## Persistence

- conversations/messages: SQLite + WAL
- permission-gated pending agent turns: versioned SQLite snapshots containing the ToolCall, an audit copy of the permission request, completed tool-step count, conversation state and exact grounded-context snapshot
- Knowledge documents/chunks: SQLite + WAL
- dense vectors: SQLite Float32 blobs
- security-scoped bookmarks: local catalog under Application Support

Conversation schema changes are applied by numbered migrations. The migration ledger must be a valid prefix of the migrations known to the running binary. Opening a database containing an unknown newer migration version **or a non-contiguous/gapped known migration history** fails closed instead of allowing writes against an ambiguous schema state.

When an approved or denied pending action is resolved, the resulting tool-history event and deletion of the pending record are committed together by the SQLite conversation store. Storage startup failure enters visible Safe Mode rather than silently replacing durable persistence with RAM.

## Crash/restart semantics

A permission pause is a durable runtime state, not a transient UI modal:

1. user input is persisted before model/tool work;
2. ToolCall + permission gate + evidence snapshot are persisted before the approval is exposed;
3. restart restores the same pending ID, concrete ToolCall ID and grounded evidence;
4. the live tool recomputes the permission request before approval can execute;
5. an approval grant is bound to the persisted ToolCall ID for one-shot authority;
6. approval/denial resolution is persisted transactionally with the tool-history event;
7. the conversation run lease remains held until the resumed model continuation completes or fails.

Current v1 side-effect tools are local Personal Memory writes/deletion; those operations are idempotent under retry. Future external side-effect tools must add an execution/idempotency ledger before they are admitted to production authority.

## Retrieval

Current baseline:

1. deterministic Unicode lexical retrieval (BM25-style correctness baseline),
2. optional dense embedding retrieval through an `EmbeddingProvider`,
3. persistent exact cosine vector search,
4. Reciprocal Rank Fusion,
5. automatic lexical fallback when embeddings are unavailable,
6. visible macOS retrieval state so dense failure is not silently hidden from the user.

The macOS client skips retrieval when Knowledge has no documents. `SQLiteVectorIndex` exposes an optional, model-specific existence check so hybrid retrieval can skip the embedding endpoint when that model has no indexed vectors. A lack of sparse matches alone does not skip semantic search.

Interactive query embeddings use a 3-second request timeout, independent from the 60-second ingestion timeout. A failed dense search opens a 30-second cooldown; subsequent searches retain sparse results without immediately retrying the failed endpoint. Cancellation propagates rather than becoming a fallback success. UI diagnostics distinguish sparse-only retrieval from dense-error fallback.

Exact vector scanning is intentionally correctness-first. An ANN/HNSW implementation can later replace the vector-index implementation without changing AgentRuntime authority or citation semantics.

## Context management

`ContextBudgetManager` reserves output and safety space, accounts for grounded evidence, and packs the newest usable history into the remaining model window. The reserved output amount is forwarded as native Ollama `options.num_predict` or OpenAI-compatible `max_tokens`. A provider-reported length truncation is an explicit error before final-answer persistence or tool-call execution.

Native Ollama requests also send `options.num_ctx` from the same context policy used by the runtime. Custom OpenAI-compatible servers must be configured separately to provide at least that context size; there is no universal context-size request field for them.

The built-in providers estimate their serialized system instructions, grounding policy, tool schemas, evidence wrappers and complete assistant/tool history, including native Ollama thinking fields. The configured system allowance is a minimum reserve. These are heuristic estimates, not tokenizer-exact counts or proof of a particular server chat template; the safety reserve remains required. Custom providers without cost information retain the legacy estimate.

History packing retains explicit system messages and the newest complete user turn with all tool results. Older turns are added whole, newest first. An oversized active turn or fixed instructions fail explicitly before the network call. Omitted history is shown in the UI and remains stored; automatic summaries are not implemented here.

SQLite synchronization preserves unchanged message rows, prepares statements once, and writes only changed/new/deleted rows within the existing save/resolution transaction. Snapshot reads/comparison and context estimation remain O(history), so this is not yet constant-time append storage or paginated loading.

## Citations

Evidence is labeled `[K1]`, `[K2]`, etc. The answer is scanned after generation. Any marker that does not exist in the exact context snapshot fails closed instead of being displayed as a trusted citation.

## Deliberately absent from v1 authority

Ilum v1 does not enable:

- shell execution
- file deletion by the model
- unrestricted directory access
- arbitrary HTTP/network action tools
- automatic code modification / SelfCoder
- background autonomous action loops
- cloud sync
- scanned-PDF OCR

Those capabilities must be designed as separate, policy-gated additions rather than hidden inside the model provider.
