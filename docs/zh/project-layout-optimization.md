# 项目目录结构与脚手架精简优化建议

对比 `napi-mbt-cli init` 生成的项目（以 `napi-mbt-csv` 为例）与 `napi-rs` 模板可以发现：当前 `napi-mbt` 在初始化与生成阶段会向项目根目录写入 **40+ 个顶层文件**，其中超过 70% 属于框架运行时源码、编译期胶水或内部元数据，导致业务源码被大量样板文件淹没，也带来了升级成本与 `moon check` / `moon test` 体验问题。

本文基于当前源码（[`cmd/napi-mbt-cli/init.mbt`](../../cmd/napi-mbt-cli/init.mbt)、[`cmd/napi-mbt-cli/generate.mbt`](../../cmd/napi-mbt-cli/generate.mbt)、[`cmd/napi-mbt-cli/build.mbt`](../../cmd/napi-mbt-cli/build.mbt)、[`cmd/napi-mbt-cli/workspace.mbt`](../../cmd/napi-mbt-cli/workspace.mbt)、[`cmd/napi-mbt-cli/cache.mbt`](../../cmd/napi-mbt-cli/cache.mbt)）以及实际接入案例，梳理目录现状、根因分析与分阶段优化方案。

---

## 1. 现状盘点：为什么根目录文件这么多

以默认 `napi-mbt-cli init` + `build` 后的项目根目录为例，顶层文件可分为 5 类：

| 类别 | 当前落盘到根目录的文件 | 数量 | 对比 `napi-rs` |
| :--- | :--- | :---: | :--- |
| **A. Vendored 运行时模板** | `napi_advanced.mbt`、`napi_arraybuffer.mbt`、`napi_bindings.mbt`、`napi_callbacks.mbt`、`napi_classes.mbt`、`napi_collections.mbt`、`napi_dates.mbt`、`napi_either.mbt`、`napi_error.mbt`、`napi_features.mbt`、`napi_iterators.mbt`、`napi_low_level.mbt`、`napi_owned_binary.mbt`、`napi_reference.mbt`、`napi_runtime.mbt`、`napi_runtime_version.mbt`、`napi_symbols.mbt`、`napi_traits.mbt`、`napi_typed_tsfn.mbt`、`napi_types.mbt`、`napi_values.mbt`、`stub.c`、`napi_callbacks.h`、`napi_lifecycle.h`、`napi_native_task.h`、`napi_native_task_runtime.h`、`napi_owned_binary.h`、`napi_worker_lifecycle.h` | **28** | **0**（作为 `Cargo.toml` 中的 `napi` crate 依赖管理） |
| **B. 内部胶水与元数据** | `napi_exports.mbt`、`napi_glue.c`、`napi_manifest.json`、`napi-mbt.schema.json` | **4** | **0**（过程宏在 `target/` 编译期展开，不落盘源码树） |
| **C. JS / TS 消费者入口** | `index.cjs`、`index.mjs`、`index.d.ts`、`index.d.cts`、`index.d.mts` | **5** | **2**（`index.js`、`index.d.ts`） |
| **D. 项目配置与业务源码** | `lib.mbt`、`moon.mod`、`moon.pkg`、`napi-mbt.json`、`package.json`、`bump.config.json`、`.gitignore`、`.github/`、`test/` | **9** | ~8（`src/lib.rs`、`Cargo.toml`、`build.rs`、`package.json` 等） |
| **E. 构建与依赖缓存目录** | `_build/`、`.mooncakes/`、`.napi-mbt/`、`artifacts/` | **4** | 2（`target/`、`node_modules/`） |

即使业务代码只有一个 `lib.mbt`，根目录里依然有 **32 个框架/生成文件** 平铺在一起。

---

## 2. 核心优化方向

### 2.1 P0：将 `init` 默认运行时切换为 `runtime: "package"`（立减 28 个文件）

**现状与问题**：
- `cmd/napi-mbt-cli/init.mbt`、`config.mbt` 和 `build.mbt` **已经实现** `--runtime package` 模式（通过 `moon.mod` 依赖 `unmbt/napi-mbt`、在 `moon.pkg` 中导入 `"unmbt/napi-mbt/runtime" @napi`，并支持 `async` 补丁），但当前 `init` 默认值仍为 `runtime = "vendored"`。
- `vendored` 模式除了平铺 28 个文件外，还强绑定 `napi_runtime_version.mbt`：每当 CLI 升级且 `runtimeTemplateVersion` 变化时，`generate` 会直接拒绝运行，用户必须手动覆盖全部 28 个文件。

**建议方案**：
1. 在 `unmbt/napi-mbt` 已发布到 mooncakes.io 的前提下，将 `napi-mbt-cli init` 的默认模式切换为 `package`，仅保留 `--runtime vendored` 作为完全离线或无包管理依赖时的显式逃生选项。
2. 同步更新 `examples/`（特别是 `examples/async-file`、`examples/streams`、`examples/native-tasks`、`examples/worker-tasks`）的测试覆盖，确保 `package` 模式在异步、流、原生任务、进程池及缓存构建下与 `vendored` 完全等价。
3. 修复 `cache.mbt` 中 `cache_fallback` 对 `package` 模式的判断逻辑，使已解析到 `.mooncakes/unmbt/napi-mbt/runtime` 的工程默认命中增量缓存。

---

### 2.2 P0：编译期胶水与内部元数据不再落盘到源码根目录（再减 4 个文件，并修复 `moon check` / `moon test`）

**现状与问题**：
`generate.mbt` 会直接把 `napi_exports.mbt`、`napi_glue.c`、`napi_manifest.json`、`napi-mbt.schema.json` 写入用户根目录，带来三个明显问题：
1. **破坏根目录 `moon check` 与 `moon test`**：当项目包含 `pub async fn` 时，`generate` 生成的 `napi_exports.mbt` 会引用 `napi_async_call_new` 等仅在 `build` 隔离工作区注入（`napi_async.mbt`）的符号。用户在项目根目录直接执行 `moon check` 或 `moon test` 时会立即报未绑定标识符错误，无法独立为业务逻辑编写并运行 MoonBit 单元测试。
2. **源码目录与 Git 历史污染**：`napi_exports.mbt` 和 `napi_glue.c` 属于编译期适配层，用户不可编辑，且 `build.mbt` 在真正编译前本来就会在隔离工作区里重新执行 `generate(staging, false)`。
3. **冗余静态文件**：每个项目都复制一份 `napi-mbt.schema.json` 既冗余又容易随 CLI 升级产生版本漂移。

**建议方案**：
1. **编译胶水仅保留在隔离工作区**：`napi_exports.mbt`、`napi_glue.c`、`napi_native_exports.mbt` 默认只在 `napi-mbt-cli build` 阶段的隔离工作区（`.napi-mbt/`）内生成，不再写入用户源码根目录。可在 `generate` 上保留 `--emit-glue`（或输出到 `.napi-mbt/generated/`）用于排障检查。
2. **精简 `moon.pkg` 样板**：既然 `package_overlay.mbt` 已经在隔离工作区自动补齐 `pkgtype(kind: "foreign_library")`、`native-stub`（`napi_glue.c` / `stub.c`）及 `link.native` 标志，用户根目录的 `moon.pkg` 只需声明业务 `import`，不再需要手写空的 `cc-flags` / `stub-cc-flags` / `cc-link-flags` 与 `"native-stub": ["napi_glue.c"]`。这样根目录 `moon check` / `moon test` 可以完全独立于 N-API 链接层正常运行。
3. **收拢元数据与 Schema**：
   - `napi_manifest.json` 移至 `.napi-mbt/manifest.json`（仅在 `prepublish` 组装 npm 发布包时按需纳入）。
   - `napi-mbt.schema.json` 改为写到 `.napi-mbt/schema.json`（或指向公开版本化 URL），在 `napi-mbt.json` 中引用 `"$schema": "./.napi-mbt/schema.json"`，不再占用根目录。

---

### 2.3 P1：整理 JS / TS 入口与源码目录结构（对标 `napi-rs` 的直观体验）

**现状与问题**：
- 业务 `.mbt` 源码、`package.json`、`moon.mod` 与 5 个生成的 JS/TS 入口（`index.cjs`、`index.mjs`、`index.d.ts`、`index.d.cts`、`index.d.mts`）全部混在根目录。
- `init` 默认写入 `bump.config.json`（绑定特定发版工具 `bumpp`）与 `.github/workflows/build.yml`，对仅用于本地集成或已有 CI/发版流程的项目来说显得冗余。

**建议方案**：
1. **支持可配置的源码目录与输出目录**：
   - 在 `napi-mbt.json` 中增加可选字段 `"outDir"`（默认 `"."` 保持向后兼容，新模板可考虑 `"dist"` 或保持精简），将 `index.cjs`、`index.mjs`、`index.d.ts`、`index.d.cts`、`index.d.mts` 以及 `napi_workers.cjs`、`napi_worker_entry.cjs` 统一输出到该目录，并由 `package.json` 的 `main` / `module` / `types` / `exports` 自动指向。
   - 在 `generate.mbt` 支持扫描子包源码目录（如 `"sourceDir": "src"`，兼容现有根目录 `"."`），让 MoonBit 源码像 `napi-rs` 的 `src/lib.rs` 一样集中管理。
2. **精简 `init` 默认模板与交互选项**：
   - 移除默认生成的 `bump.config.json`（或改为 `--with-release` 可选）。
   - 提供 `--no-ci` 标志控制是否生成 `.github/workflows/build.yml`。
   - 提供 `--cjs-only` / `--esm-only` 快捷选项（对应 `napi-mbt.json` 的 `cjs` / `esm` 开关），单模块项目无需额外生成 `index.d.cts` / `index.d.mts`。

---

### 2.4 P1：隔离工作区与增量缓存复制优化（实战发现的连带问题）

在 Windows 上用 `napi-mbt-csv`（启用 `moonbitlang/async@0.22.10`）实测时，还暴露出两个值得同步修复的工程问题：

1. **`.mooncakes/` 依赖全量递归复制开销与 Windows 路径失败**：
   - `workspace.mbt` 的 `copy_build_workspace` 与 `cache.mbt` 的 `sync_cache_tree` 会把 `.mooncakes/moonbitlang/async` 整棵目录树（包含上游 `examples/`、`*_test.mbt`、`README.md` 等大量非编译文件）复制到 `.napi-mbt/cache/<hash>/workspace/.mooncakes/...`。
   - 这不仅显著拖慢构建与哈希计算，在 Windows 上还会触发缓存同步阶段的路径打开错误（例如 `.../examples/udp_ping_pong/deprecated.mbt: The system cannot find the path specified`），迫使用户回退到 `--no-cache`。
   - **优化建议**：复制 `.mooncakes/<owner>/<repo>` 时过滤掉依赖包内部与编译无关的目录和文件（如 `examples/`、`docs/`、`tests/`、`*_test.mbt`、`*_wbtest.mbt`），同时在 Windows 上统一路径规范化与目录创建逻辑。
2. **英文文档中的异步依赖版本号未同步**：
   - [`docs/async.md`](../async.md)、[`docs/native-tasks.md`](../native-tasks.md)、[`docs/streams.md`](../streams.md)、[`docs/support.md`](../support.md) 中仍写着 `moonbitlang/async@0.22.5`，而当前 CLI（`0.4.0`）与中文文档实际要求固定为 `0.22.10`，容易误导用户。建议将版本号统一由单一常量或文档检查脚本校验。

---

## 3. 优化前后根目录对比

完成 P0 + P1 优化后，一个标准 `napi-mbt-cli init` 项目的根目录可从 **40+ 个文件** 缩减到 **7~8 个核心文件**，与 `napi-rs` 保持同等清晰度：

```text
# 优化前（当前默认 vendored + 胶水落盘）
my-addon/
├── 21 个 napi_*.mbt（vendored runtime）
├── 6 个 napi_*.h + stub.c
├── napi_exports.mbt / napi_glue.c
├── napi_manifest.json / napi-mbt.schema.json
├── index.cjs / index.mjs / index.d.ts / index.d.cts / index.d.mts
├── bump.config.json
├── lib.mbt / moon.mod / moon.pkg / napi-mbt.json / package.json
├── .gitignore / .github/ / test/
└── _build/ / .mooncakes/ / .napi-mbt/ / artifacts/

# 优化后（默认 package runtime + 胶水留在 .napi-mbt/ + 可选 dist/）
my-addon/
├── .gitignore
├── lib.mbt            # 或 src/lib.mbt
├── moon.mod           # 仅声明 unmbt/napi-mbt 依赖
├── moon.pkg           # 极简 import，无需手写 native-stub 与空 link 块
├── napi-mbt.json
├── package.json
├── dist/              # 生成的 index.cjs / index.mjs / index.d.*（可配置）
└── test/
    ├── smoke.cjs
    └── smoke.mjs
```

---

## 4. 建议实施顺序

| 阶段 | 改动范围 | 收益 | 兼容性 |
| :--- | :--- | :--- | :--- |
| **Phase 1** | 补齐 `package` runtime 下的 `async` / `streams` / `nativeTasks` / `workerTasks` / cache 回归测试，将 `init` 默认值切为 `package` | 新项目根目录立减 **28 个文件**，CLI 升级不再卡运行时模板版本 | 保留 `--runtime vendored` 与现有项目零破坏 |
| **Phase 2** | 将 `napi_exports.mbt`、`napi_glue.c`、`napi_manifest.json`、`napi-mbt.schema.json` 收拢至 `.napi-mbt/`；简化默认 `moon.pkg` | 再减 **4 个文件**，并彻底恢复根目录 `moon check` / `moon test` 可用性 | `generate --emit-glue` 保留调试能力；旧项目手工 `moon.pkg` 仍被 `package_overlay.mbt` 兼容 |
| **Phase 3** | 增加 `outDir` / `sourceDir` 配置、移除默认 `bump.config.json`、过滤 `.mooncakes/` 缓存复制中的 `examples/` 与测试文件、同步英文文档 `0.22.10` 版本号 | 目录结构与 `napi-rs` 齐平，Windows 增量缓存构建更稳更快 | 新字段全部提供向后兼容默认值 |

相关文档参见：[构建、加载器与监听模式](build.md)、[与 napi-rs 的对齐情况](napi-rs-comparison.md) 与 [路线图](roadmap.md)。
