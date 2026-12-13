# 架构演进、性能优化与功能拓展计划（Plan & Tasks）

本文档基于对 `napi-mbt` 现有实现、MoonBit `1.0.0-rc1` 工具链（含 `moonbitlang/core/async` 与原生 C 运行时）以及参考项目 `napi-rs` 的深度对比制定，作为后续迭代的工程规划（Plan）与可执行任务清单（Task Backlog）。

相关背景文档：[软件设计说明（SDD）](sdd.md) · [异步运行时适配器](async-adapter.md) · [性能基准](performance.md) · [与 napi-rs 对比](napi-rs-comparison.md) · [路线图](roadmap.md)。

---

## 总体路线与阶段划分

| 阶段 | 核心目标 | 关键产出 |
| :--- | :--- | :--- |
| **Phase 1：零轮询异步与热路径性能（P0）** | 彻底消除异步定时器轮询与人工延迟，压降 FFI 对象/二进制转换与热构建开销，修复解析边界隐患 | 事件驱动异步唤醒、POSIX 持久化 I/O 线程池、`struct`/`TypedArray` 零多余分配、无中转热构建、Schema 与 CST 修复 |
| **Phase 2：对标 `napi-rs` 核心体验补齐（P1）** | 补齐现代 TS/JS 生态工程体验、类与并发高阶抽象及跨平台自动化发布闭环 | `Symbol.dispose`（`using`）、自动 `camelCase`、无构造器工厂类、强类型 `NapiTask` 与解码型 TSFN、`const`/命名空间、`artifacts` CLI |
| **Phase 3：MoonBit 原生特色能力与 `core/async` 统一（P1–P2）** | 发挥 MoonBit 多后端同源编译、具名 ADT、`suberror` 受检错误与 `.mbti` 接口优势，完成标准库异步合流 | `--fallback js/wasm` 通用包、具名 `enum` 判别联合、`suberror` 强类型错误协议、`.mbti` 跨包类型消解、`worker_threads` 隔离计算池、`core/async` 无补丁接入 |

---

## Track A：异步运行时高性能重构（对标 `napi-rs` 消除轮询）

### 1. 现状根因诊断：为什么当前 `pub async fn` 存在轮询与调度开销？

对比 `internal/async-adapter/` 与 `napi_native_task_runtime.h` 的实际代码，当前异步路径存在 **5 个具体的延迟与性能瓶颈**：

1. **`nativeTasks` 在协程中以 1 ms 定时器循环轮询（`native_tasks.mbt.patch`）**
   - `napi_mbt_native_start` 底层已经使用了 Node 原生的 `napi_create_async_work`，其完成回调 `napi_mbt_task_complete`（`napi_native_task_runtime.h`）**本来就在所属 JS 线程执行**；
   - 但 `napi_mbt_task_complete` 仅设置了 `c->done = 1` 而未唤醒协程，导致 MoonBit 侧通过 `while napi_native_status(handle) == 0 { sleep(1) }` 反复注册 libuv 定时器轮询完成状态（受 OS 计时器精度影响，实际单次唤醒延迟可达 1–15 ms）。
2. **立即就绪协程被强制降速为 1 ms 定时器（`napi_async.h`）**
   - 当 `EmbeddedLoop::next_wake()` 返回 `delay == 0`（即 `@coroutine.has_immediately_ready_task() == true`，例如协程让出、`TaskGroup` 子任务就绪、`NapiAsyncIterator` 推拉握手、`sleep(0)`）时，`napi_async.h` 执行了 `uv_timer_start(context->timer, ..., delay ? delay : 1, 0)`，人为把 `0 ms` 变成了 **`1 ms` 定时器休眠**。
3. **缺少同步首轮执行（Eager First Poll）且每次唤醒均走 `uv_timer_start(..., 0, 0)`**
   - JS 调用 `pub async fn`、`NapiJsPromise` settle 或 `NapiAsyncIterator` notify 时，未像 JS 原生 `async function` 或 `napi-rs` 那样在当前调用栈同步执行到第一个挂起点（快速命中缓存或参数失败时原本可零定时器直接返回已决 Promise），而是全部推入下一轮 libuv timer 阶段。
4. **双层事件循环、跨线程 Condvar 乒乓握手与 POSIX 逐任务创建线程（`thread_pool.c.patch`）**
   - 虽然补丁版本 8 引入了 `napi_mbt_event_waiter` + `uv_async_t`（在 `waiter` 正常启用时返回 `-3` 替代了早期的 2 ms 固定轮询，仅在无 `waiter` 或异常恢复时回退 2 ms），但每个 `napi_env` 仍需额外维护一套独立 `epoll`/`kqueue`/`IOCP`、一个常驻 `waiter` 线程（每次事件就绪都要经历 `poll -> uv_async_send -> cond_wait -> 主线程收割 -> cond_signal` 跨线程同步），以及一套独立 C I/O 线程池；
   - 更严重的是，在 Linux/macOS 分支（`thread_pool.c.patch` `#ifndef _WIN32`）中，`worker_loop` 执行完单个 I/O job 后直接退出线程，每次复用 worker 都要执行 `pthread_join` + `pthread_create`，大文件分块读写会频繁创建和销毁 OS 线程。
5. **`NapiAsyncPromise` 构造开销偏重（`napi_async.mbt.patch`）**
   - 为避免 `Worker.terminate()` 时未决 `napi_deferred` 泄漏，每次调用 `pub async fn` 都要新建 1 个 MoonBit 闭包 + 2 个 `NapiCallback` 资源并写入哈希表、动态查找 `globalThis.Promise` 并执行 `new Promise(...)`（约 15 次 N-API 调用与 3 次资源表分配）。

### 2. `napi-rs` 异步架构对照与 MoonBit 适配边界

- **`napi-rs` 的做法**：
  1. **多线程 Tokio 模式（`crates/napi/src/tokio_runtime.rs`）**：利用 Rust `Send + 'static` 与原子引用计数 `Arc`，在全局 Tokio 工作窃取线程池上直接跑 Future 与 Reactor；仅在任务最终完成时通过 `JsDeferred`（底层为单个无锁队列 + `uv_async_t` 的 `napi_threadsafe_function`）向 JS 线程推送一次 `SendableResolver` 完成 `napi_resolve_deferred`，**全程零定时器、零轮询**。
  2. **libuv 原生任务模式（`AsyncTask` / `impl Task`）**：直接基于 `napi_create_async_work`，libuv 工作线程跑 `compute`，libuv 完成后直接在 JS 线程回调 `resolve` 结算 `napi_deferred`。
  3. **单线程宿主驱动模式（`crates/async-runtime` `CurrentThread`）**：同步 poll 到 `Pending`，仅通过无引用的 TSFN 推送唤醒（push-based turn）与精确截止时间 timer relay 驱动，绝不固定间隔轮询。
- **MoonBit 的关键物理边界**：
  - MoonBit 原生后端对象头使用 **非原子 27-bit 引用计数**（`moonbit.h`），普通 MoonBit 协程闭包与堆对象不能像 Rust `Send` Future 那样在多线程间并发读写 RC。
  - 因此，**MoonBit 协程逻辑与 RC 操作必须留在所属 JS 线程（或拥有独立堆的隔离实例中），但所有 I/O 等待、后台计算和完成通知完全可以改为像 `napi-rs` 一样的 100% 纯事件推送（Zero-Polling Push）+ 直接复用 Node 的 libuv 事件循环与线程池！**

### 3. Track A 任务清单

- [ ] **Task A1：全面消除定时器轮询与人工延迟（Zero-Polling Push 驱动）**
  - **涉及文件**：`internal/async-adapter/napi_async.h`、`internal/async-adapter/napi_async.mbt.patch`、`internal/async-adapter/native_tasks.mbt.patch`、`napi_native_task_runtime.h`、`docs/async-adapter.md`、`docs/zh/async-adapter.md`
  - **具体改动**：
    1. **Eager First Poll**：`NapiAsyncCall::start` 提交协程后，立即在当前同步 N-API 回调栈帧内执行首轮有界 `step()`；若协程未挂起即完成，当场 settle Promise 并跳过任何 `uv_timer_start` / `uv_async_send`。
    2. **移除 `nativeTasks` 的 `sleep(1)` 轮询**：在 `napi_mbt_task_context` 中挂接完成唤醒回调；`napi_mbt_task_complete` 在所属 JS 线程触发时直接唤醒等待的 MoonBit 协程并在 `napi_callback_scope` 内推进一次 `tick`，彻底删除 `while status == 0 { sleep(1) }`。
    3. **修复 `delay == 0` 降速 1 ms 问题**：在 `EmbeddedLoop::step` 中按时间预算（如单轮最多 N 步或 250 µs）批量排空同步就绪协程队列；若仍有剩余就绪任务需要让出给 JS I/O，使用 `uv_timer_start(..., 0, 0)` 或 `uv_check_t` 零延迟让出，禁止将 `0` 改为 `1` ms。
    4. **清理 2 ms 轮询回退与同步文档**：确保任何含阻塞 I/O 的环境强制启用 `uv_async_t` 事件唤醒，移除 `blocked_tasks > 0 => 2 ms` 轮询路径，并同步更新中英文 `async-adapter.md` 文档描述。
- [ ] **Task A2：POSIX 持久化线程池修复与原生 libuv I/O 后端直连**
  - **涉及文件**：`internal/async-adapter/thread_pool.c.patch`、`internal/async-adapter/embedded.mbt.patch`、`internal/async-adapter/napi_async.h`、`cmd/napi-mbt-cli/build.mbt`
  - **具体改动**：
    1. **短期止血**：将 POSIX `worker_loop` 改为基于 `pthread_mutex_t` + `pthread_cond_t` 的常驻工作线程复用循环（与 Windows `WaitForSingleObject` 对齐），消除每次文件读写 `pthread_create` + `pthread_join` 的系统调用风暴。
    2. **中期架构升级（libuv 原生融合）**：直接对接 `napi_get_uv_event_loop(env, &loop)` 提供的 Node 宿主 libuv 实例——文件/DNS 操作走 `uv_fs_t` / `uv_getaddrinfo_t`（或 `napi_async_work` 复用 Node `UV_THREADPOOL_SIZE` 线程池），套接字/FD 走 `uv_poll_t`，定时器走 `uv_timer_t`。彻底省去每个 `napi_env` 额外的 `epoll`/`kqueue`/`IOCP` 实例、常驻 `napi_mbt_event_waiter` 线程及跨线程 condvar 乒乓锁。
- [ ] **Task A3：C 层轻量化 `Promise` / `napi_deferred` 结算机制**
  - **涉及文件**：`internal/async-adapter/napi_async.h`、`internal/async-adapter/napi_async.mbt.patch`
  - **具体改动**：将 `NapiAsyncPromise` 下沉到 C 层：在 `napi_mbt_environment` 上缓存单个 `Promise` 构造器 `napi_ref` 与静态 C executor `napi_callback`，通过栈上指针直接捕获 `resolve`/`reject` 两个原始 `napi_ref` 并挂入环境侵入式链表（Worker 退出时统一 `napi_delete_reference`），消除每次 `async fn` 调用创建 3 个 MoonBit 资源对象与哈希表插入的开销。
- [ ] **Task A4：内置零依赖微任务协程执行器与 `moonbitlang/core/async` 迁移**
  - **涉及文件**：`runtime/`、`cmd/napi-mbt-cli/async_patch.mbt`、`generator/async.mbt`
  - **具体改动**：
    1. **分级异步运行时**：对仅使用 `NapiJsPromise`、`NapiAsyncIterator`、自定义回调而不依赖 OS 文件/网络 I/O 的 `pub async fn`，在 `unmbt/napi-mbt/runtime` 内基于 MoonBit 编译器内置协程原语（`%async.suspend` / `%async.run`）直接提供零外部依赖的微任务调度器，用户无需安装 `moonbitlang/async@0.22.10` 即可导出 `pub async fn`。
    2. **协同上游切换 `moonbitlang/core/async`**：向上游 `moonbitlang/core` 提交非阻塞 Host-Driven Loop SPI（支持多实例 `Scheduler`/`EventLoop` 切换、线程池 `no_signal_hijack` 不篡改 Node 的 `SIGUSR1`/`SIGCHLD`/`SIGINT`、`EventBusWaiter` 唤醒回调携带 `void *ctx`），完成后废弃源码补丁机制，全面切换至标准库 `moonbitlang/core/async`。

---

## Track B：转换热路径、二进制 API、构建缓存与解析器优化

- [ ] **Task B1：结构体属性读写热路径零分配与批量定义**
  - **涉及文件**：`napi_values.mbt`、`stub.c`、`generator/conversions.mbt`、`runtime/`
  - **具体改动**：
    1. 新增接收静态 `Bytes` 字面量属性名（如 `b"label"`）的内部 API `napi_field_get_static` / `napi_field_set_static`，消除 `napi_field_get` / `napi_field_set` 在每次调用及成功路径上动态执行 `@utf8.encode(name)` 和拼接 `@utf8.encode("Reading field: " + name)` 的堆分配。
    2. 生成器对 `struct` 的 `ToNapiValue` 生成 C/FFI 批量属性写入（单次 `napi_define_properties(env, obj, count, descriptors)`），并在 N-API 10 下支持按 `napi_env` 缓存预创建的 `napi_value` property key。
- [ ] **Task B2：`Napi*Array` 与 `NapiBufferView` 消除二次拷贝并补全集合接口**
  - **涉及文件**：`napi_owned_binary.h`、`napi_owned_binary.mbt`、`napi_arraybuffer.mbt`、`napi_collections.mbt`、`runtime/`
  - **具体改动**：
    1. 在 `napi_owned_binary.h` 的 `napi_mbt_write_owned_binary` 中移除 `temporary = malloc(...)` 中转缓冲，直接向 `napi_create_arraybuffer` 返回的 `data` 内存执行窄化写入或 `memcpy`。
    2. 为所有 `Napi*Array` 补充 `op_get`、`op_set`、`iter`、`from_fixed_array`、`as_fixed_array`（或 `blit`），避免用户被迫通过 `to_array()` 在 `FixedArray[T]` 与 `Array[T]` 之间整块二次拷贝。
    3. 为零拷贝 `NapiBufferView` 补充批量 `blit_to_bytes` / `copy_from_fixed_array` 以及多字节读写方法（`load_u16_le`、`load_i32_le`、`load_f64_le` 等），避免逐字节跨 FFI 调用 `load8`/`store8`；为 `NapiSet[T]` 补充 `contains` 与 `iter`。
- [ ] **Task B3：增量构建与 `--watch` 去临时盘中转（目标热构建 < 300 ms）**
  - **涉及文件**：`cmd/napi-mbt-cli/build.mbt`、`cmd/napi-mbt-cli/cache.mbt`、`cmd/napi-mbt-cli/workspace.mbt`
  - **具体改动**：
    1. 在 `.napi-mbt/cache/` 引入基于 `(mtime, size) -> content_digest` 的快速文件指纹索引，对未变更的源码和只读 `.mooncakes/` 依赖跳过全量二进制重读（解决当前单次构建 4–5 遍全树读盘问题）。
    2. 在启用缓存时，用内存 Overlay Map 合成生成代码与配置补丁，直接增量同步至持久化缓存工作区 `.napi-mbt/cache/<id>/workspace`，省去每次在系统 `%TEMP%` 创建和递归删除完整 `napi-mbt-build-*` 临时目录的磁盘 I/O。
- [ ] **Task B4：生成器纯 CST 类型解析重构与 `self` 语法支持**
  - **涉及文件**：`generator/types.mbt`、`generator/strict.mbt`、`generator/classes.mbt`
  - **具体改动**：
    1. 将 `parse_value_type` 与 `parse_signature` 从“拼接无空格字符串再前后缀匹配”重构为直接遍历 Tree-sitter CST 类型语法节点，彻底修复回调返回以 `raise` 结尾的类型名（如 `Appraise`）被误截断、以及具名错误 `raise CustomError` 无法识别的问题。
    2. 在类成员方法（`@napi method` / `getter` / `setter`）中支持 MoonBit 惯用的无类型标注接收者 `pub fn Counter::inc(self) -> Int` 以及 `self : Self`。
- [ ] **Task B5：运行时单一事实源收敛、Schema 同步与 MoonBit 1.0 原生链接演进**
  - **涉及文件**：`runtime/`、`scripts/sync-runtime.mbtx`、`cmd/napi-mbt-cli/config_schema.mbt`、`napi-mbt.schema.json`、`cmd/napi-mbt-cli/package_overlay.mbt`
  - **具体改动**：
    1. 将 `runtime/` 作为运行时唯一源码事实源，将仓库根目录的示例测试导出迁移至 `tests/`，保持根包 `pkg.generated.mbti` 干净。
    2. 在 `config_schema.mbt` 的 `features` 中补齐 `config.mbt` 已支持的 `"date"`、`"set"`、`"iterator"`、`"symbol"`，并增加测试门禁确保根目录 `napi-mbt.schema.json` 与 `config_schema()` 输出严格一致。
    3. 验证移除 `MOONBIT_NEW_NATIVE=0` 后的 MoonBit 1.0 默认原生后端兼容性，并评估由 `moon build` 产出 `foreign_library` 静态库后直接调用宿主 C 链接器生成 `.node`（替代当前改写为 `executable` 产出 `.exe` 再重命名的临时方案）。

---

## Track C：对标 `napi-rs` 的工程与运行时能力补齐

- [ ] **Task C1：支持 ECMAScript 显式资源管理（`Symbol.dispose` / `Symbol.asyncDispose`）**
  - **涉及文件**：`generator/class_c.mbt`、`generator/classes.mbt`、`generator/types.mbt`、`stub.c`、`internal/async-adapter/streams.js`
  - **具体改动**：在原生类原型、返回闭包以及 `NapiIterator` 上，当运行时存在 `Symbol.dispose` 时自动挂载 `[Symbol.dispose]` 指向 `dispose`/`close`（对 `NapiAsyncIterator` 挂载 `[Symbol.asyncDispose]`），并在 `index.d.ts` 生成对应类型签名，原生支持 TS 5.2+ `using` / `await using` 语法。
- [ ] **Task C2：函数/字段自动 `camelCase` 命名转换与免重复 `@napi` 导出指令**
  - **涉及文件**：`generator/directives.mbt`、`generator/strict.mbt`、`generator/structures.mbt`、`generator/conversions.mbt`
  - **具体改动**：
    1. 支持在 `pub fn` 上直接使用文档指令 `/// @napi`（或 `/// @napi fn("customName")`）导出函数，默认将 MoonBit `snake_case` 函数名自动转换为 JS/TS `camelCase`，无需重复书写 `#export_name`。
    2. 支持在 `struct` 与类成员上通过 `/// @napi rename_all("camelCase")` 和字段级 `/// @napi js_name("...")` 映射属性名。
- [ ] **Task C3：原生类（Class）高阶能力补齐**
  - **涉及文件**：`generator/directives.mbt`、`generator/classes.mbt`、`generator/class_c.mbt`、`napi_lifecycle.h`
  - **具体改动**：
    1. **工厂专属类（无公共 `new`）**：允许 `@napi class` 不声明 `@napi constructor`（JS 直接 `new` 时抛 `TypeError`），仅通过 `@napi static`（含 `pub async fn` 静态异步工厂）或其它导出函数构造返回。
    2. **自定义原生析构钩子**：支持 `@napi finalize`（或实现特定清理接口），在 `.dispose()` 和 V8 GC finalizer 触发时确定性释放关联的外部 C 内存/句柄。
    3. **类级迭代器协议与字段直出**：支持在类方法上标记 `@napi iterator` / `@napi async_iterator`，并支持对 `pub` 结构体字段自动生成 getter/setter。
- [ ] **Task C4：一等公民 `NapiTask` 与端到端强类型 `NapiTypedThreadsafeFunction`**
  - **涉及文件**：`napi_typed_tsfn.mbt`、`stub.c`、`napi_native_task_runtime.h`、`generator/`
  - **具体改动**：
    1. 对标 `napi-rs` 的 `impl Task`，提供声明式后台计算任务抽象（主线程提取输入 -> libuv 线程池执行纯计算 -> 主线程通过 `ToNapiValue` 还原强类型返回值并结算 `napi_deferred`，内置 `AbortSignal` 取消）。
    2. 升级 `NapiTypedThreadsafeFunction[T]`：支持注册 JS 线程侧解码转换器 `(NapiEnv, Bytes) -> NapiValue raise`（或对同线程 producer 直接走 `ToNapiValue`），使 JS 回调直接收到强类型对象 `T` 而非原始 `Buffer`，并在生成器与 `.d.ts` 中提供精确的函数签名推导；可选支持等待 JS 回调返回的 `Promise<R>`。
- [ ] **Task C5：常量导出（`pub const`）、JS 命名空间与 TS 类型逃生舱**
  - **涉及文件**：`generator/strict.mbt`、`generator/directives.mbt`、`generator/outputs.mbt`
  - **具体改动**：
    1. 支持通过 `/// @napi const` 导出 MoonBit `pub const` 标量与字符串常量。
    2. 支持 `/// @napi namespace("fs")` 将函数、类、类型与常量聚合导出到嵌套对象及 TS `export namespace fs { ... }`。
    3. 支持 `/// @napi ts_type("...")`、`@napi ts_args_type("...")`、`@napi ts_return_type("...")` 与 `@napi skip_typescript`，方便使用低层 `NapiValue`/`NapiObject`/`NapiExternal` 时精确定义 TypeScript 类型。
- [ ] **Task C6：多平台 CI 产物归集 CLI（`artifacts`）与 `win32-arm64-msvc` 扩展**
  - **涉及文件**：`cmd/napi-mbt-cli/`、`cmd/napi-mbt-cli/init.mbt`、`generator/loader.mbt`
  - **具体改动**：
    1. 新增 `napi-mbt-cli artifacts` 子命令，自动将 GitHub Actions 矩阵下载的多平台构件归集校验到 `artifacts/<triple>/napi_mbt.node` 并衔接 `prepublish`。
    2. 升级 `napi-mbt-cli init --with-release`，一键生成包含 Linux x64/arm64（gnu + musl）、macOS x64/arm64/universal、Windows x64（及规划中的 `win32-arm64-msvc`）构建矩阵与 `npm publish --provenance` 的完整发布工作流。

---

## Track D：MoonBit 专属特色拓展（超越 `napi-rs` 的差异化能力）

- [ ] **Task D1：同源多后端 Universal Addon（`native` + `js` / `wasm-gc` 自动降级）**
  - **核心价值**：利用 MoonBit 独有的一套源码直出 `--target native`、`--target js`、`--target wasm-gc` 的编译器能力，无需像 `napi-rs` 那样依赖沉重的 `@emnapi/runtime` 与 WASI 线程 polyfill，即可实现跨 Node 原生、浏览器、Cloudflare Workers、Deno、Bun 与 WebContainer 的同源分发。
  - **涉及文件**：`cmd/napi-mbt-cli/config.mbt`、`cmd/napi-mbt-cli/build.mbt`、`generator/loader.mbt`、`cmd/napi-mbt-cli/package_metadata.mbt`
  - **具体改动**：
    1. 在 `napi-mbt.json` 新增可选配置 `"fallback": "js" | "wasm"`。
    2. 对不依赖原生 C stub 的纯 MoonBit 导出，驱动 `moon build --target js`（或 `wasm`）生成回退产物，并自动包裹一层与原生 C 边界语义完全一致的 JS 校验/转换胶水（例如 32 位整数边界检查、`Int64 <-> bigint`、结构体/枚举格式转换），共享同一份 `index.d.ts`。
    3. 在 `package.json` `"exports"` 中自动生成 `"browser"` / `"workerd"` 条件入口，并在 Node 加载器提供无预编译 `.node` 平台时的可选优雅回退开关。
- [ ] **Task D2：MoonBit 具名载荷 `enum`（ADT）到扁平 TypeScript 判别联合映射**
  - **核心价值**：让 MoonBit 的带标签代数数据类型（如 `Move(x~ : Int, y~ : Int)`）在 TS 侧拥有最自然的联合类型收窄体验，告别 `{ tag: "Move", args: [number, number] }` 的位置数组包裹。
  - **涉及文件**：`generator/structures.mbt`、`generator/conversions.mbt`、`generator/directives.mbt`
  - **具体改动**：
    1. 当 `enum` 构造器参数均为带标签参数（`label~ : T`）时，自动序列化为扁平对象 `{ tag: "Move", x: 1, y: 2 }` 并生成对应的 TypeScript 判别联合 `{ tag: "Move"; x: number; y: number }`（混合位置参数变体仍兼容 `args` 元组，或可通过指令显式指定风格）。
    2. 支持 `/// @napi tag("type")` 自定义判别字段名称，以及对全无载荷枚举支持 `/// @napi number_enum` 导出数字枚举。
- [ ] **Task D3：MoonBit `suberror` 语言级受检错误的强类型跨语言协议**
  - **核心价值**：发挥 MoonBit 函数签名原生携带具体受检错误类型（`-> Ret raise ParseError`）的独特优势（Rust 宏边界只能看到擦除后的 `napi::Error`）。
  - **涉及文件**：`generator/strict.mbt`、`generator/structures.mbt`、`generator/outputs.mbt`、`napi_error.mbt`
  - **具体改动**：
    1. 解析函数签名中的具名错误类型 `raise ConcreteError`；若 `ConcreteError` 为包内导出的 `pub(all) suberror`，自动为其每个错误变体生成结构化 JS `Error` 转换（自动设置稳定的 `error.code` 并挂载强类型 `error.data` 载荷对象）。
    2. 在 `index.d.ts` 中自动导出对应的错误载荷联合类型 `ConcreteErrorData`、JSDoc `@throws` 标注以及类型守卫函数 `isConcreteError(err: unknown)`。
    3. 支持可选指令 `/// @napi result`，将该导出在 JS/TS 侧包装为不抛异常的判别联合 `{ ok: true; value: T } | { ok: false; error: ConcreteErrorData }`。
- [ ] **Task D4：打通 `.mbti` 官方接口消解与 MoonBit 标准库生态类型**
  - **涉及文件**：`generator/`、`cmd/napi-mbt-cli/generate.mbt`、`napi_traits.mbt`
  - **具体改动**：
    1. 读取当前包及 `.mooncakes/` 依赖由 `moon info` 生成的 `.mbti` 接口文件，支持跨包引用 `struct`/`enum`（如 `@models.Order`）、`pub type` 类型别名（含泛型别名实例化）以及单字段 Newtype 元组结构体（`pub struct UserId(Int64)` 透明映射为 `bigint` + TS Branded Type 可选标注）。
    2. 支持 `/// @napi json_codec` 指令，对任何已 `derive(ToJson, FromJson)` 的复杂 MoonBit 类型一键生成桥接代码。
    3. 原生支持 `StringView`、`BytesView`、`FixedArray[T]` 以及 `@immut/hashmap.HashMap`、`@immut/array.T` 等 MoonBit 标准库不可变容器。
- [ ] **Task D5：下一代 `workerTasks` —— 基于 `worker_threads` + 紧凑二进制协议 / Wasm 堆隔离池**
  - **核心价值**：在严格遵守“MoonBit 非原子 RC 堆绝不跨线程共享”安全前提下，用线程级开销替代当前 `child_process.fork` 子进程池的内存占用与进程 IPC 序列化开销。
  - **涉及文件**：`internal/workers/`、`generator/workers.mbt`、`cmd/napi-mbt-cli/workers.mbt`
  - **具体改动**：
    1. 由生成器为 `workerTasks` 函数的参数与返回值自动派生紧凑二进制编解码器（`Bytes` / `ArrayBuffer` zero-copy transfer list），替代通用结构化克隆 / IPC 管道传输。
    2. 支持为纯计算 `workerTasks` 编译独立线性内存的 `--target wasm` 内核运行于 Node `worker_threads` 线程池中：每个 Worker 线程拥有完全物理隔离的 MoonBit RC 堆（绝对无数据竞争、无需全局锁串行化），同时获得微秒级调度延迟与真正的多核并行吞吐。

---

## 验证与门禁标准（Definition of Done）

所有上述任务在合入前均须满足本仓库既有门禁，并补充对应基准或消费端测试：

1. **静态与单元门禁**：`moon check --target native --warn-list +73 --deny-warn` 与 `moon test --target native` 全绿；运行时改动执行 `moon run scripts/sync-runtime.mbtx --check`。
2. **异步性能与稳定性门禁（针对 Track A）**：
   - `moon run scripts/benchmark.mbtx` 对比零延时异步调用、`nativeTasks` 往返延迟、文件分块读取吞吐与空闲 CPU 唤醒次数（空闲与等待 I/O 期间定时器触发次数必须为 `0`）；
   - `moon run scripts/async-runtime-test.mbtx` 与 `moon run scripts/native-tasks-test.mbtx` 覆盖 `AbortSignal` 取消、连续 12+ 次强制 `Worker.terminate()` 退出无挂起、无内存/句柄泄漏。
3. **构建缓存性能门禁（针对 Task B3）**：`moon run scripts/build-cache-test.mbtx <cli> --benchmark` 验证无变更热构建与单文件修改增量耗时，并确保失效一致性测试不退化。
4. **内存安全与跨版本消费者门禁**：通过 Windows/Linux ASan & LSan（`moon run scripts/sanitizer-test.mbtx`）、CJS/ESM 双加载器、TypeScript `NodeNext` + `Bundler` 类型检查，以及 `moon run scripts/docs-check.mbtx` 文档检查。
