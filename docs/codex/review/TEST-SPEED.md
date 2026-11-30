# 分级测试与执行提速审阅包

日期：2026-11-30。分支：`codex/round4`。基线：`462171e01f1d0dbde16d24c9bf70d7729145bcc5`。

## 第 0 步

- 工作区干净，无需 stash；已 fetch、checkout `codex/round4`、pull `--ff-only`，与远端一致。
- 历史完整日志 `.tools/hotfix-final-full-suite.log`：227 个目标，0 失败。当前数量以清单去重后的实际目标为准，不使用任务书中约数 226。
- 历史日志没有逐目标时间戳。曾启动旧命令补采计时；用户随后明确「不需要跑旧基线，只需要做好加速」，已立即结束该进程树及等待它的队列。保留 `.tools/test-speed/baseline/` 的部分日志，不再补跑，也不将部分结果称作完整基线或完整前 20 名。

## 实作计划

> 执行方式：当前会话直接实施。需求与发布动作已由任务书授权。

**目标：** 日常按改动选测，全部无头目标可安全并行，完整验收保留所有原目标并增加明确的图形与导出阶段。

**结构：** `run.ps1` 保留运行、编辑和导出入口，测试入口委托 Python 标准库调度器。`tests/suites/map.json` 校验选测映射；清单标记 serial 和阶段；日志、耗时及覆盖集合写入每次运行的独立目录。

**约束：** Godot 4.6.3 标准版；不修改玩法、剧情或存档 schema；原测试不删减、不放宽；只正常推送 `codex/round4`。

### 任务 1：清单、选测和可核对的覆盖集合

- [x] 先添加行为测试，覆盖未知文件回退、已暂存/未暂存/未跟踪/删除文件、目录映射、参数目标去重及清单错误拒绝。
- [x] 保留原清单顺序与发现去重语义，加入 smoke、serial 和 Full 阶段标记；所有 JSON 严格校验。
- [x] 记录原目标集合，确保 Standard 与 Full 图形/导出分区没有遗漏原目标。

### 任务 2：隔离、并行、导入缓存和失败汇总

- [x] 用真实子进程测试并行上限、serial 屏障、重启组共享目录、其他目标目录不同、Quick fail-fast、全部失败汇总与非零退出码。
- [x] 每目标独立 APPDATA/LOCALAPPDATA/XDG/TEMP，重启组共享专用目录；Godot 4.6.3 命令行能力以本机 `--help` 与实际探针确认。
- [x] 根据 git 改动和缓存状态决定 import；UID 警告只补导入一次，保留首次输出并重跑受影响目标。
- [x] 所有目标输出独立日志；输出完整耗时表、JSON 和 CSV 汇总。

### 任务 3：入口、持续集成与一次验收（按用户后续指令收窄）

- [x] 接入 `-Quick`、`-Standard`、`-Full`、`-Jobs`，保留 `-Test` 为 Full 别名；更新 AGENTS 测试规则、features。
- [x] Quick 验证单 UI 文件选测、故障拦截与恢复；提交前只完成当前这一次 Standard。用户随后明确「不需要做耗时对比表」「不需要跑full」，本次不运行 Full，也不重复无头验收。
- [x] 临时改坏 UI，验证 Quick 抓到，精确恢复后再跑 Quick；不保留故意破坏。
- [x] 自检后提交 `[TEST] 分级测试、按改动选测与并行执行` 并推送。

## 审查重点

- 未匹配文件不能静默漏测，git 查询失败不能当作无改动。
- 重启 write/read、TITLE 与端口服务不能被并行拆开或互相干扰。
- Python unittest discovery 的子文件必须与旧 runner 一致去重。
- 引擎非零退出、SCRIPT ERROR/ERROR、导入失败均不能汇总成成功。
- 不为提速更改测试断言、测试超时或游戏内容。

## 功能验证

开发行为回归 27 项通过；单 UI 文件 Quick 首轮 11／0，故意引入 UI 语法错误后在第二个目标被拦截，后续九个目标未启动。恢复文件后再次 Quick 11／0，恢复前后实现摘要一致。Standard 已完成：228 个目标通过，0 失败，退出码 0；输出汇总 42,639 条 checks、543 项 Python 测试。未制作耗时对比表。

旧基线补量、耗时对比表及本次 Full 实跑均按用户后续指令取消。已保留 Quick 与故障演练日志，并只完成这一次新的 Standard。Full 命令及其完整清单保留，本次不宣称 Full 已实跑通过。

Standard 独立回执：`.tools/test-runs/test_a4d0fed6fe06438b8576291807f425cf/summary.json`，退出码 0；同目录保存每目标日志和 timings.csv。原 230 个声明目标中，三项既有本地美术可选排除保持不变，原 227 个实际目标全部保留，新增 `tests/runner` 一组；缺失目标为 0。实现文件摘要核对一致，导入次数 0，复用现有缓存。

外层计时队列在 Standard 完成后因审阅文档更新触发摘要保护退出，Full 未启动；该退出属于取消后续阶段，Standard 自身结果仍为 228／0。

## 待确认与已知未完成

待确认：无。实现、Quick 故障演练、一次 Standard 及目标覆盖核对已完成。本任务只修改测试工具与文档，没有画面改动，未新增截图。

可选 Ubuntu CI 暂未启用：现有 toolchain.json 仅锁定并校验 Windows 引擎包，Web 构建器仍使用 Windows 引擎路径。本次没有经过核验的 Linux 工具链与跨平台完整结果，因此不提交未经验证的 Ubuntu workflow；预览发布及正式发布工作流保持原状。

## 实作与静态审查记录

- 入口为 `run.ps1 -Quick/-Standard/-Full -Jobs N`；`-Test` 是 Full 别名。PowerShell 原运行、编辑、Windows 导出分支保留。
- 原 runner 实际没有 GPU／实包阶段。Standard 保留原 230 个声明目标（原有本地美术可选条件不变，实际 227），并新增调度器单元测试；Full 额外执行 4 个 GPU 目标与 2 个 Web 导出／字体目标。新增阶段单列，不伪称旧检查数原已包含这些阶段。
- `map.json` 有严格字段、路径、版本、清单与目标校验；单层 `*` 不跨目录，`**` 可递归；Git 查询逐一合并分支、索引、工作树和未跟踪文件，删除与中文空格路径均覆盖。
- Godot 本机 `--help` 没有 `--user-data-dir`。实际双进程探针使用不同 APPDATA／XDG 父目录，写入同一个 `user://runner-isolation-probe.txt` 后读回各自内容，证实隔离。重启组共用组目录，其余每目标独立；TITLE、重启、HTTP 与 runner 的嵌套进程探针均为 serial 屏障。
- 应用一次静态审查，确认原目标未缺失。修正暂存净差异漏选、Godot 出错后未退出、UID 重试重复／越过 Quick 首错、导入指纹遗漏外部 `.import`、空缓存及失败回执缺失。对应真实子进程／临时仓库回归先红后绿；没有修改既有测试断言或超时。
- UID 恢复最多追加一次导入，保留首次日志，重启组使用新的重试编号；独立失败不会启动后续 Quick 目标。导入与引擎启动失败仍生成本次失败 JSON、CSV 和 latest 指针。
- 额外核对既有跨目标依赖：真实开案快照的两个生产者、剧情通关回执生产者标为 serial，确保依赖它们的目标从本轮已完成的真实保存结果读取；保留原目标顺序。单元测试内部故意打印的 UID 夹具不会触发项目缓存补导入。
- `-BenchmarkUi scripts/ui/case_board.gd` 用于这次单 UI 文件选测演练；会醒目标记 `simulated=true`，不能代替任务完成验收。各级别回执记录 commit 与工作树摘要；本次按后续要求只完成 Standard，不实跑 Full。

## 文件清单

- `scripts/dev/run.ps1`：三个测试级别、Jobs 与兼容 Test 入口。
- `tools/suite_catalog.py`：清单、serial 标记、映射校验与 Git 选测。
- `tools/suite_runner.py`：隔离环境、并行／串行队列、失败与 UID 恢复、导入缓存及每目标日志／JSON／CSV。
- `scripts/dev/test-http.ps1`、`scripts/dev/test-person-http.ps1`：接受当前测试进程的专用数据根目录与引擎路径。
- `tests/suites/map.json`、`base.txt`、`runner.txt`、`full_gpu.txt`、`full_export.txt`：选测、串行依赖与阶段清单；原目标及参数保留。
- `tests/runner/test_suites.py`、`test_runner.py`、`user_dir_probe.gd`：选择、隔离、并发、首错停止、真实 Godot 进程及错误回执回归。
- `tests/web/export_check.py`：Full 阶段调用现有实包构建器与产物检查；本次按指令不执行。
- `AGENTS.md`、`docs/features.md`、本审阅包：新测试规则与实现记录。
