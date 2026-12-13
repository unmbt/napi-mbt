# Architecture Evolution, Performance Optimization, and Feature Plan

This document translates the architectural review of `napi-mbt`, the MoonBit `1.0.0-rc1` toolchain (`moonbitlang/core/async` and native C runtime), and the `napi-rs` reference implementation into a phased engineering plan and actionable task backlog.

Related specifications: [Software Design Description (SDD)](sdd.md) · [Embedded Async Adapter](async-adapter.md) · [Conversion Performance](performance.md) · [Development Priorities](roadmap.md) · [简体中文版计划](zh/optimization-plan.md).

---

## Phased Delivery Overview

| Phase | Primary Goal | Key Deliverables |
| :--- | :--- | :--- |
| **Phase 1: Zero-Polling Async & Hot-Path Performance (P0)** | Eliminate timer polling and artificial scheduling delays in async paths, remove redundant FFI allocations/copies, speed up warm builds, and harden CST parsing | Push-driven async wakeups, persistent POSIX I/O workers, zero-extra-alloc struct/TypedArray conversions, direct in-memory workspace cache sync, CST & JSON Schema fixes |
| **Phase 2: `napi-rs` Ergonomics & Ecosystem Parity (P1)** | Match modern JS/TS DX, class lifecycle hooks, typed background task abstractions, and automated multi-platform release tooling | `Symbol.dispose` (`using`), auto `camelCase`, factory-only classes, declarative `NapiTask` & decoded typed TSFN, `const`/namespaces/TS overrides, `artifacts` CLI |
| **Phase 3: MoonBit-Native Differentiators & `core/async` Unification (P1–P2)** | Leverage MoonBit multi-target compilation, labeled ADTs, checked `suberror` types, and `.mbti` interfaces; retire source-patched async dependency | `--fallback js/wasm` universal packages, flat discriminated unions for labeled `enum`, typed `suberror` error protocol, `.mbti` cross-package resolution, `worker_threads` isolated Wasm/binary pools, patch-free `core/async` |

---

## Track A: Event-Driven Async Runtime Redesign (Eliminating Timer Polling)

### 1. Root-Cause Diagnosis of Current Async Overhead

Auditing `internal/async-adapter/` and `napi_native_task_runtime.h` reveals **five concrete latency and CPU bottlenecks**:

1. **1 ms Timer Polling Loop in `nativeTasks` (`native_tasks.mbt.patch`)**
   - `napi_mbt_native_start` already uses Node's native `napi_create_async_work`, and its completion hook `napi_mbt_task_complete` (`napi_native_task_runtime.h`) **already runs on the owning JS thread**;
   - However, `napi_mbt_task_complete` only sets `c->done = 1` without waking the awaiting coroutine, forcing MoonBit to poll via `while napi_native_status(handle) == 0 { sleep(1) }` (adding 1–15 ms OS timer latency per native task).
2. **Artificial 1 ms Timer Throttle on Immediately Ready Coroutines (`napi_async.h`)**
   - When `EmbeddedLoop::next_wake()` returns `delay == 0` (`@coroutine.has_immediately_ready_task() == true`, e.g., coroutine yield, `TaskGroup` child wakeup, `NapiAsyncIterator` handoff, or `sleep(0)`), `napi_async.h` schedules `uv_timer_start(context->timer, ..., delay ? delay : 1, 0)`, turning a `0 ms` ready yield into a **1 ms timer sleep**.
3. **Lack of Eager Synchronous First Poll & Macrotask Timer Hop on Submission**
   - Calling `pub async fn`, settling `NapiJsPromise`, or notifying `NapiAsyncIterator` always defers execution through `uv_timer_start(..., 0, 0)` instead of polling synchronously up to the first suspension point in the caller's stack frame.
4. **Duplicate Reactor, Cross-Thread Condvar Ping-Pong & Per-Job `pthread_create` on POSIX (`thread_pool.c.patch`)**
   - While patch version 8 added `napi_mbt_event_waiter` + `uv_async_t` (returning `-3` instead of the older 2 ms steady-state polling timer whenever `waiter` is active, keeping 2 ms only as a fallback), each `napi_env` still allocates its own `epoll`/`kqueue`/`IOCP` bus, a dedicated waiter thread doing a `poll -> uv_async_send -> cond_wait -> cond_signal` roundtrip per readiness batch, and a separate C I/O worker pool;
   - On Linux and macOS (`#ifndef _WIN32` in `thread_pool.c.patch`), `worker_loop` exits after executing a single job, causing `napi_mbt_async_wake_worker` to run `pthread_join` + `pthread_create` on every file read/write chunk.
5. **Heavy `NapiAsyncPromise` Construction (`napi_async.mbt.patch`)**
   - To avoid leaking unsettled `napi_deferred` handles on `Worker.terminate()`, each `pub async fn` call allocates a MoonBit closure + two `NapiCallback` resources in the per-env resource hash table and invokes `new globalThis.Promise(...)` (~15 N-API calls per invocation).

### 2. Comparison with `napi-rs` and MoonBit's Non-Atomic RC Constraint

- **How `napi-rs` achieves zero-polling async**:
  1. **Multi-thread Tokio (`crates/napi/src/tokio_runtime.rs`)**: Rust futures are `Send + 'static` (atomic `Arc`), running off-thread on a global Tokio work-stealing pool and pushing a single `SendableResolver` into a `JsDeferred` (`napi_threadsafe_function` backed by `uv_async_t`) once complete—zero timers and zero polling.
  2. **`AsyncTask` (`impl Task`)**: Uses `napi_create_async_work` (`compute` on libuv worker pool, `resolve` directly on JS thread).
  3. **Single-thread `CurrentThread` (`crates/async-runtime`)**: Polls synchronously until `Pending` and uses push-only TSFN host turns plus exact timer deadlines.
- **MoonBit's architectural boundary**:
  - MoonBit native heap objects use **non-atomic 27-bit reference counts** (`moonbit.h`), so MoonBit user coroutines and heap values must stay on their owning JS thread (or inside physically isolated heaps).
  - Within that boundary, `napi-mbt` can achieve **100% zero-polling push wakeups** and reuse Node's own libuv loop and worker pool directly.

### 3. Track A Task Checklist

- [ ] **Task A1: Eliminate All Timer Polling and Artificial 1 ms / 2 ms Scheduling Delays**
  - **Files**: `internal/async-adapter/napi_async.h`, `internal/async-adapter/napi_async.mbt.patch`, `internal/async-adapter/native_tasks.mbt.patch`, `napi_native_task_runtime.h`, `docs/async-adapter.md`, `docs/zh/async-adapter.md`
  - **Actions**:
    1. **Eager First Poll**: Run the initial coroutine turn synchronously inside `NapiAsyncCall::start` up to its first suspension point; if it completes immediately, settle the Promise in the same stack frame with zero libuv handle activity.
    2. **Push-Driven `nativeTasks` Completion**: Attach a coroutine wakeup callback to `napi_mbt_task_context` so `napi_mbt_task_complete` wakes the coroutine and runs a scheduler tick directly on the JS thread, deleting `while status == 0 { sleep(1) }`.
    3. **Remove `delay == 0 -> 1 ms` Throttle**: Drain ready coroutine chains within a bounded per-tick budget (e.g., step count / microsecond cap) and yield via `0 ms` / `uv_check_t` rather than a `1 ms` timer when ready work remains.
    4. **Retire 2 ms Fallback & Sync Docs**: Require event-driven `uv_async_t` wakeups whenever OS I/O is active, remove the 2 ms polling fallback, and update `docs/async-adapter.md` and `docs/zh/async-adapter.md`.
- [ ] **Task A2: Persistent POSIX Worker Threads & Direct Node libuv I/O Backend**
  - **Files**: `internal/async-adapter/thread_pool.c.patch`, `internal/async-adapter/embedded.mbt.patch`, `internal/async-adapter/napi_async.h`, `cmd/napi-mbt-cli/build.mbt`
  - **Actions**:
    1. **Immediate POSIX Fix**: Keep POSIX I/O worker threads alive across jobs in a `pthread_cond_wait` loop (matching Windows `WaitForSingleObject`), eliminating per-job `pthread_create` + `pthread_join`.
    2. **Direct libuv Integration**: Back MoonBit async file/DNS/socket/timer operations directly with Node's `uv_loop_t` (`napi_get_uv_event_loop`) via `uv_fs_t`, `uv_getaddrinfo_t`, `uv_poll_t`, and `uv_timer_t`, removing the duplicate per-env `epoll`/`kqueue`/`IOCP` bus, dedicated `napi_mbt_event_waiter` thread, and cross-thread condvar handshake.
- [ ] **Task A3: Lightweight C-Level Promise / Resolver Lifecycle**
  - **Files**: `internal/async-adapter/napi_async.h`, `internal/async-adapter/napi_async.mbt.patch`
  - **Actions**: Cache the `Promise` constructor `napi_ref` and a single static C executor `napi_callback` per `napi_mbt_environment`, capturing raw `resolve`/`reject` `napi_ref` handles in an intrusive C list cleaned up on Worker teardown—cutting per-call Promise overhead by ~80%.
- [ ] **Task A4: Zero-Dependency Microtask Coroutine Driver & `moonbitlang/core/async` Migration**
  - **Files**: `runtime/`, `cmd/napi-mbt-cli/async_patch.mbt`, `generator/async.mbt`
  - **Actions**:
    1. Ship a lightweight built-in coroutine driver (using MoonBit's `%async.suspend` / `%async.run` intrinsics) inside `unmbt/napi-mbt/runtime` so `pub async fn` exports that only await `NapiJsPromise` / `NapiAsyncIterator` work with zero external dependencies.
    2. Upstream a minimal non-blocking Host-Driven Loop SPI to `moonbitlang/core/async` (swappable per-env `Scheduler`/`EventLoop`, `no_signal_hijack` worker pool preserving Node's `SIGUSR1`/`SIGCHLD`/`SIGINT`, and `void *ctx` in `EventBusWaiter` wakeup callbacks) to retire `moonbitlang/async@0.22.10` source patching completely.

---

## Track B: Conversion Hot Paths, Binary APIs, Build Cache, and Parser Hardening

- [ ] **Task B1: Zero-Allocation Struct Property Access & Batched Object Construction**
  - **Files**: `napi_values.mbt`, `stub.c`, `generator/conversions.mbt`, `runtime/`
  - **Actions**: Emit static `Bytes` field-name literals (`b"field"`) from the generator, format error strings lazily only when `status != 0`, batch struct output properties into a single `napi_define_properties(env, obj, N, descriptors)` call, and optionally cache N-API 10 property keys per `napi_env`.
- [ ] **Task B2: Eliminate Redundant Binary Copies & Expand `Napi*Array` / `NapiBufferView` APIs**
  - **Files**: `napi_owned_binary.h`, `napi_owned_binary.mbt`, `napi_arraybuffer.mbt`, `napi_collections.mbt`, `runtime/`
  - **Actions**: Write directly into `napi_create_arraybuffer`'s `data` pointer in `napi_owned_binary.h` (removing `temporary = malloc(...)`); expose `op_get`, `op_set`, `iter`, `from_fixed_array`, and `as_fixed_array` on all `Napi*Array` wrappers; add bulk `blit` and multi-byte typed readers/writers (`load_i32_le`, `load_f64_le`, etc.) on `NapiBufferView`; add `contains` and `iter` on `NapiSet[T]`.
- [ ] **Task B3: Fast Incremental Builds & `--watch` Without Temp-Dir Full Copies (< 300 ms Warm Build)**
  - **Files**: `cmd/napi-mbt-cli/build.mbt`, `cmd/napi-mbt-cli/cache.mbt`, `cmd/napi-mbt-cli/workspace.mbt`
  - **Actions**: Cache `(mtime, size) -> digest` metadata so unchanged sources and immutable `.mooncakes/` packages are not re-read 4–5 times per build; synthesize generated files and overlays in memory and sync directly into `.napi-mbt/cache/<id>/workspace` without staging full copies through `%TEMP%`.
- [ ] **Task B4: Pure CST Type Parsing & Idiomatic `self` Receiver Support**
  - **Files**: `generator/types.mbt`, `generator/strict.mbt`, `generator/classes.mbt`
  - **Actions**: Parse types directly from Tree-sitter CST nodes instead of space-stripped token strings (fixing `has_suffix("raise")` truncating return types ending in `raise` such as `Appraise`, and supporting `raise ConcreteError`); allow idiomatic untyped `self` and `self : Self` in class methods.
- [ ] **Task B5: Single Runtime Source of Truth, Schema Sync, and MoonBit 1.0 Native Linking**
  - **Files**: `runtime/`, `scripts/sync-runtime.mbtx`, `cmd/napi-mbt-cli/config_schema.mbt`, `napi-mbt.schema.json`, `cmd/napi-mbt-cli/package_overlay.mbt`
  - **Actions**: Make `runtime/` the single source of truth and move root demo exports into `tests/`; add `"date"`, `"set"`, `"iterator"`, and `"symbol"` to `config_schema.mbt` and keep root `napi-mbt.schema.json` verified in CI; test MoonBit 1.0 default native backend without `MOONBIT_NEW_NATIVE=0` and evaluate linking `foreign_library` static archives directly into `.node`.

---

## Track C: `napi-rs` Feature Parity

- [ ] **Task C1: ECMAScript Explicit Resource Management (`Symbol.dispose` / `Symbol.asyncDispose`)**
  - Alias `[Symbol.dispose]` on generated classes, returned callbacks, and `NapiIterator` (and `[Symbol.asyncDispose]` on `NapiAsyncIterator`) with matching TypeScript declarations for `using` / `await using`.
- [ ] **Task C2: Automatic `snake_case` -> `camelCase` Naming & Standalone `/// @napi` Function Exports**
  - Allow `/// @napi` directly on `pub fn` (defaulting to `camelCase` JS export names without mandatory `#export_name`), plus `@napi rename_all("camelCase")` and `@napi js_name("...")` on struct fields and class members.
- [ ] **Task C3: Advanced Class Capabilities**
  - Support factory-only classes without a public JS constructor, `@napi finalize` native cleanup hooks, class `[Symbol.iterator]` / `[Symbol.asyncIterator]` protocols, and automatic field getters/setters.
- [ ] **Task C4: Declarative `NapiTask` & Decoded End-to-End `NapiTypedThreadsafeFunction[T]`**
  - Provide an `impl Task`-style off-thread compute + JS-thread typed resolve abstraction, and upgrade `NapiTypedThreadsafeFunction[T]` so JS callbacks receive decoded typed values `T` (with generated `.d.ts` signatures and optional `Promise` return awaiting) instead of raw `Buffer`s.
- [ ] **Task C5: `pub const` Exports, JS Namespaces (`@napi namespace("...")`), and TypeScript Override Directives (`@napi ts_type("...")`)**
- [ ] **Task C6: `napi-mbt-cli artifacts` Command, Full Matrix Release Workflow Template, and `win32-arm64-msvc` Target**

---

## Track D: MoonBit-Specific Extensions (Beyond `napi-rs`)

- [ ] **Task D1: Multi-Target Universal Addons (`native` + `js` / `wasm-gc` Automatic Fallback)**
  - Compile pure-MoonBit exports from the exact same `.mbt` source via `moon build --target js` (or `wasm`) with identical boundary validation and shared `index.d.ts`, emitting `"browser"` / `"workerd"` package export conditions and optional `.node` fallback without `@emnapi` runtime overhead.
- [ ] **Task D2: Labeled MoonBit `enum` (ADT) -> Flat TypeScript Discriminated Unions**
  - Map labeled enum variants (`Move(x~ : Int, y~ : Int)`) directly to idiomatic `{ tag: "Move"; x: number; y: number }` objects (with customizable `@napi tag("type")` and `@napi number_enum`).
- [ ] **Task D3: Checked `suberror` Typed Error Protocol & Optional `@napi result` Mode**
  - Inspect `-> Ret raise ConcreteError` signatures to serialize `pub(all) suberror` variants into structured JS `Error`s with typed `.code` and `.data` fields, generated TS type guards (`isConcreteError`), and an optional non-throwing `{ ok: true; value: T } | { ok: false; error: E }` export mode.
- [ ] **Task D4: `.mbti` Interface Resolution & Standard Library Ecosystem Integration**
  - Consume `moon info`-generated `.mbti` files to resolve cross-package types (`@pkg.Type`), `pub type` aliases, and tuple-struct newtypes; add `@napi json_codec` for `derive(ToJson, FromJson)` types; support `StringView`, `BytesView`, `FixedArray[T]`, and `@immut/*` containers.
- [ ] **Task D5: Next-Generation `workerTasks` via `worker_threads` + Generated Binary Codecs & Isolated Wasm Heaps**
  - Replace `child_process.fork` IPC overhead with generated compact binary codecs (`ArrayBuffer` transfer) and `worker_threads` hosting isolated per-thread MoonBit Wasm instances—achieving true multi-core MoonBit parallelism with zero shared-RC data races.

---

## Verification Gates (Definition of Done)

1. **Compiler & Unit Gates**: `moon check --target native --warn-list +73 --deny-warn`, `moon test --target native`, and `moon run scripts/sync-runtime.mbtx --check`.
2. **Async Latency & Zero-Polling Gates (Track A)**: `moon run scripts/benchmark.mbtx` (verifying zero timer wakeups while idle or waiting on OS I/O, sub-millisecond `nativeTasks` wakeup, and eager sync settlement), `moon run scripts/async-runtime-test.mbtx`, and `moon run scripts/native-tasks-test.mbtx` (including `AbortSignal` and repeated `Worker.terminate()` teardown).
3. **Build Cache Gate (Task B3)**: `moon run scripts/build-cache-test.mbtx <cli> --benchmark` verifying warm build latency and cache invalidation soundness.
4. **Sanitizer, Consumer & Docs Gates**: Windows/Linux ASan & LSan (`moon run scripts/sanitizer-test.mbtx`), CJS/ESM + `NodeNext`/`Bundler` TypeScript checks, and `moon run scripts/docs-check.mbtx`.
