# R4 网页分阶段加载

基线为从 origin/codex/round4 取得的 `7000055`。测量在 `D:\MagicStore-loadperf` 运行。使用 Godot 4.6.3 官方单线程 Web 模板、本机 Chrome 158.0.8127.37、1920×1080、环回 HTTP 和每轮独立冷缓存浏览器上下文。音乐为仓库合成测试包。

## 分包与交互

- world 在网页启动后异步下载。非阻塞进度条显示传输量和校验状态，前往依赖 world 的页面时保留等待、取消和失败重试。
- oracle 在第一次进入翻牌步骤时才下载、校验和挂载。等待时显示「洗牌中…」，牌面在包就绪后出现。恢复到翻牌阶段的旧档也经过这道入口。
- music 在首帧绘制后启动，等待 world 完成或失败。加载期间 BGM 保持静音，设置里的失败提示和重试继续可用。
- 下载分块读入，SHA-256 校验逐帧让出。并行下载各用独立 HTTPRequest，挂载串行且两次之间至少相隔一个处理帧。读取块从 Godot 默认的 64 KiB 调为 1 MiB，减少浏览器传完数据后 Godot 仍需轮询的帧数。[Godot 4.6.3 HTTPRequest](https://github.com/godotengine/godot/blob/4.6.3-stable/doc/classes/HTTPRequest.xml#L231-L233) · [Web HTTPClient](https://github.com/godotengine/godot/blob/4.6.3-stable/platform/web/http_client_web.cpp#L152-L173)

## 本地实测

每列为一次完整的实际点击路径。下载取浏览器 Resource Timing 的请求起点至 responseEnd。挂载取 `ProjectSettings.load_resource_pack` 调用前后的 Godot 时钟。翻牌等待到首张牌可操作为止。基线从自动化发出点击前计时，最终版从实际鼠标按下事件计时，前者含驱动定位开销。最长阻塞取 Chrome Long Tasks，并与相邻绘制回调的间隔交叉核对。

| 指标 | 改前 | 最终版 |
|---|---:|---:|
| world 下载 | 5,251.9 ms | 5,317.4 ms |
| world 挂载 | 4.5 ms | 3.9 ms |
| oracle 下载 | 219.8 ms | 610.4 ms |
| oracle 挂载 | 1.7 ms | 2.5 ms |
| music 下载（合成包） | 4.7 ms | 4.3 ms |
| music 挂载（合成包） | 1.0 ms | 1.2 ms |
| 点击开门到首帧 | 36.32 s | 41.53 s |
| 开门后最长主线程任务 | 36.31 s | 41.53 s |
| 开门后最长相邻绘制回调间隔 | 36.31 s | 41.53 s |
| 第一次进入翻牌步骤 | 0.28 s | **3.13 s** |

基线的 oracle 在打开案件之前已加载，所以当时点击翻牌步骤没有资源等待。阶段调度初版保留 64 KiB 读块，翻牌等待为 11.45 秒，浏览器网络传输耗时 0.58 秒，oracle 挂载耗时 1.4 毫秒。调大异步读取块后，按真实鼠标事件计时的 3.13 秒达到 5 秒目标。最终版三个延迟包体积分别为 12,409,644、24,309,580、68,108 字节，与基线大小一致。

**3 秒的主线程连续阻塞目标未达到。** 最终版另一次与原生夹具生成并行的采样测得 71.08 秒，说明本机启动耗时波动较大。这段任务发生在 world 挂载之前。首帧探针在阶段调度候选版上还测到，人物、历史、工作台等初始化阶段约 13 秒，标题界面初始化约 6 秒。首帧后的交互路径还有一次 14.85 秒长任务。首屏加载文本可见，主线程长任务期间进度动画会停顿。

原始数据在 `.tools/loadperf/debug/measure-1.json`、`.tools/loadperf/after-retry/measure-1.json`、`.tools/loadperf/final/measure-1.json` 和 `.tools/loadperf/final-pointer/measure-1.json`。临时测量脚本和导出记录位于 `.tools/loadperf/` 与 `.tools/r3-web/builds/`。

## 验证

- 本地测试音乐导出通过 24 项包检查、483 项资源加载检查和 16 项分包检查。
- 无音乐 Web 实导出 16 项通过。Web Python 专项 28 项通过，滚轮专项 19 项通过。
- Chromium 测试音验收通过。首帧后才请求音乐，下载结束后约 1.02 秒检测到音乐，自动三次失败后可在设置手动重试。
- Chromium 两条翻牌路径均通过。world 请求被扣住时首案可独立加载 oracle，第二案从存档进入。两条路径等候期间均未翻牌，oracle 就绪后可操作。
- Chromium 5 Mbps 启动验收通过。工坊的等待可取消，再次请求复用同一次 world 下载，挂载后自动进入工坊。旧缓存清理后仍能继续存档，无关缓存条目保留。
- 1280×720 的 world 等候在 `.tools/loadperf/startup-final/waiting-5mbps.png`，1920×1080 的 oracle 等候在 `.tools/loadperf/oracle-serial/first-oracle-waiting.png`。
- 第二案夹具生成脚本报告 415 项通过、1 项失败，失败项为委托弹窗被操作反馈遮挡。生成的存档确认为 `fixed_bread`。
- 自动审批认为完整 shop_ui 超出当前测试范围并拦截了该命令。画面取自 tests/web 的浏览器验收。

## 文件

- `scripts/ui/web_resource_packs.gd` 和 `data/ui/web_packs.json` 实现资源包调度、分帧挂载与等待提示。
- `scripts/ui/main.gd` 将音乐启动接到网页首帧信号。
- `scripts/ui/case_flow.gd` 和 `scripts/ui/case_board.gd` 在翻牌步骤及旧档恢复时等候牌包。
- `tests/web/web_startup_acceptance.py`、`tests/web/web_oracle_acceptance.py` 和 `tests/web/web_audio_acceptance.py` 覆盖实际点击路径和资源加载时序。
- `docs/features.md` 记录当前网页行为。

## 首帧初始化优化

分阶段资源包沿用上一节的行为。本轮以 `7000055` 为冷缓存对照，以 `c3e3ff7` 为函数追踪入口。在同一台机器使用 Chrome 158.0.8127.37 的独立浏览器上下文，1920×1080，禁用 HTTP 缓存，使用 Godot 4.6.3 官方单线程 Web 模板和相同合成音乐夹具。

### 函数定位

函数时间包含其同步子调用，同一列中的父函数和子函数不能相加。临时探针的 Godot 单调时钟与 Chrome 的首帧事件对齐。原始记录位于 `.tools/initperf/profile-7000055/chrome.json` 和 `.tools/initperf/profile-c3e3ff7/chrome.json`。探针导出用于定位，时间对比表使用无函数探针的导出。

| 点击「开门」至首帧，`c3e3ff7` 前十 | 文件 | 耗时 | 工作 |
|---|---|---:|---|
| `_ready` | `scripts/ui/main.gd` | 37.584 s | 创建主界面、标题、各辅助窗口和前台 |
| `_build_people_window` | `scripts/ui/main.gd` | 16.693 s | 实例化档案窗口与人物控制树 |
| `_build_title` | `scripts/ui/main.gd` | 8.171 s | 创建标题控制并接菜单信号 |
| `_ready` | `scripts/ui/title_control.gd` | 8.160 s | 读取配置、绘制标题与检查资源 |
| `_build` | `scripts/ui/title_control.gd` | 4.320 s | 创建标题图层、菜单和纸面窗口 |
| `_build_save_window` | `scripts/ui/main.gd` | 4.230 s | 创建存档簿和确认弹窗 |
| `show_screen` | `scripts/ui/main.gd` | 3.877 s | 实例化初始前台，连接界面并刷新 |
| `missing_resources` | `scripts/ui/title_config.gd` | 3.752 s | 核对标题资源、字体和灯光像素 |
| `_build_shell` | `scripts/ui/main.gd` | 3.674 s | 建顶栏、底部导航和操作反馈控件 |
| `_ready` | `scripts/ui/shop_front.gd` | 3.634 s | 建前台背景、手账和营业入口 |

标题制作名单的 `scripts/ui/title_credits.gd::_ready` 为 3.624 秒。历史记录窗口 `scripts/ui/main.gd::_build_history_window` 在 `7000055` 为 1.233 秒。工坊预热在这两轮被 world 未就绪条件跳过。工坊的页面创建现归入实际导航路径。

旧的 14.85 秒采样没有记录输入标签或函数栈。沿同一路径重放 `c3e3ff7` 后，观察到「新建」触发的 13.782 秒长任务和「接待首客」触发的 11.516 秒长任务，下面按可定位的任务报告。

| 首帧后新建存档长任务，`c3e3ff7` 前十 | 文件 | 耗时 | 工作 |
|---|---|---:|---|
| `execute_action_async` | `scripts/core/game_state.gd` | 7.093 s | 异步入口调用现有保存事务 |
| `execute_action` | `scripts/core/game_state.gd` | 7.092 s | 分派新建动作 |
| `_new_game` | `scripts/core/game_state.gd` | 7.064 s | 生成存档并同步通知界面 |
| `_refresh` | `scripts/ui/main.gd` | 5.847 s | 刷新主界面及前台 |
| `refresh` | `scripts/ui/shop_front.gd` | 5.818 s | 刷新前台营业状态 |
| `_refresh_journal` | `scripts/ui/shop_front.gd` | 4.241 s | 重建手账队列和头像行 |
| `_prewarm_next_guest_portrait` | `scripts/ui/main.gd` | 3.795 s | 同步预拼咨询区的首客头像 |
| `prepare_guest_portrait` | `scripts/ui/consultation.gd` | 3.790 s | 选择首客外观与表情 |
| `configure` | `scripts/people/portrait.gd` | 3.782 s | 查找头像部件并组装图层 |
| `_rebuild` | `scripts/people/portrait.gd` | 2.751 s | 创建图层、绘制纹理与表情覆盖 |

接待首客的主要调用为 `scripts/core/game_state.gd::_commit`（7.906 秒）、`scripts/ui/main.gd::_refresh`（7.490 秒）和 `scripts/ui/shop_front.gd::_refresh_journal`（7.396 秒）。保存成功后的同步通知会先重建即将离开的前台，紧接着 `show_screen` 又渲染咨询区（2.264 秒）。此外首帧后后台预热咨询区的 `scripts/ui/consultation.gd::_ready` 单次耗时 6.116 秒。

### 改动收益

- 延迟辅助窗口。旧追踪中的档案 16.693 秒、存档簿 4.230 秒、历史窗口 0.811 秒及制作名单 3.624 秒都移出了首帧路径。候选追踪在首帧前没有这些调用。工坊与其他非首屏页面只在首次导航时创建，随后复用当前存档的页面缓存。
- 导出期查表。标题资源检查从 3,751.7 ms 降至候选追踪的 9.6 ms。导出器生成 151 个头像部件源校验和，运行时用于缓存键。旧追踪中 `_source_digest` 单次最高 147.8 ms，候选追踪未记录到达到 5 ms 门槛的同名调用。最终导出相对 `7000055` 的 core 增加 27,056 字节，三个延迟包的体积一致。
- 移走同步肖像预热。新建过程中移除了旧版 3.795 秒的 `_prewarm_next_guest_portrait` 调用。可见头像按层分帧准备，等待期间显示剪影。
- 合并已提交后的刷新。首客入座路径的 `_commit` 从旧追踪的 7.906 秒降到候选追踪的 0.789 秒。旧版在该调用内用于即将离开的前台手账的 7.396 秒刷新，在候选对应窗口中未再出现。
- 分帧处理主界面、标题、资源等待卡、咨询区和案板。只拆首屏阶段的第一轮中，首客入座后的最长任务是 6.31 秒。加入咨询区和案板分帧后，中间版同一路径测得 2.75 秒，最终包首轮测得 4.60 秒，仍有超标样本。初始化进度来自浏览器实际观察到的加载卡变化。

这些数值来自不同诊断轮次，且部分函数时间相互包含。可复查的候选函数追踪位于 `.tools/initperf/profile-initperf-v3/chrome.json`。

### 本地冷缓存与限速对比

自动化从浏览器收到「开门」鼠标按下事件开始计时。首帧取加载页收到的游戏首帧回调。前台可操作取实际新建存档、关闭店规与阅读早报后，前台接待按钮（`FrontPrimaryPaper`）首次可点击，自动化没有加入人工停顿。最长任务取 Chrome Long Tasks，统计区间为开门至前台可操作。5 Mbps 由 Chrome DevTools Protocol 从网页导航起限速。

| 网络与指标 | 基线 `7000055` | 最终版 | 最终版复测 |
|---|---:|---:|---:|
| 本地冷缓存 · 开门至首帧 | 32.89 s | 19.57 s | 17.95 s |
| 本地冷缓存 · 开门至前台可操作 | 47.14 s | 33.84 s | 32.45 s |
| 本地冷缓存 · 开门至前台最长任务 | 32.89 s | 8.77 s | 6.41 s |
| 5 Mbps · 开门至首帧 | 29.36 s | 14.58 s | — |
| 5 Mbps · 开门至前台可操作 | 42.77 s | 22.09 s | — |
| 5 Mbps · 开门至前台最长任务 | 29.36 s | 6.40 s | — |
| 5 Mbps · 导航至前台可操作 | 130.69 s | 110.17 s | — |

最终包的两次本地冷缓存采样均未达到 3 秒主线程阻塞和 15 秒前台可操作目标。首次咨询区在两次最终包采样中的最长任务为 4.60 和 4.49 秒。中间候选版曾测得 3.73 秒最长任务和 19.21 秒前台可操作，最终包读数以上表为准。浏览器在首帧前实际收到了 20%、30%、40%、50%、60%、70%、80%、100% 的进度值。长任务仍会暂停进度卡的重绘。

原始记录在 `.tools/initperf/7000055-local.json`、`.tools/initperf/7000055-5mbps.json`、`.tools/initperf/v4-local.json`、`.tools/initperf/v4-repeat.json` 和 `.tools/initperf/v4-5mbps.json`。

### 验证

- 原生专项共 1,572 项通过、0 失败。第二案夹具 802 项、标题 531 项、头像 170 项、网页初始化 56 项、重启读档 13 项。第二案夹具在两种窗口尺寸下通过了原先的委托反馈遮挡断言。
- Web 静态和分包检查共 590 项通过、0 失败。Python 检查 28 项、滚轮 19 项、合成音乐包 24 项、运行时资源 487 项、延迟包 16 项、无音乐导出 16 项。
- Chromium 启动、翻牌和标题音频三项验收通过。5 Mbps 下可取消等待并复用原 world 下载，挂载后自动进入工坊，清缓存后可继续存档。首案在 world 未就绪时可完成 oracle 加载，第二案可从存档恢复并翻牌。合成音乐在首帧后请求，可在自动失败后手动重试。翻牌验收复查了路径和状态，3.13 秒为分阶段版本上一节的独立等待计时。
- 工坊 GPU 测试 11 项通过、2 项失败。两项鼠标研磨失败在 `c3e3ff7` 用同一 GPU 重现，日志在 `.tools/initperf/test-crafting_ui-gpu.log` 和 `.tools/initperf/test-crafting_ui-c3e3ff7.log`。
- 1280×720 的 world 等候截图在 `.tools/initperf/startup-acceptance/waiting-5mbps.png`。1920×1080 的 oracle 等候截图在 `.tools/initperf/oracle-acceptance/first-oracle-waiting.png`。

### 改动文件

- 加载进度和界面初始化涉及 `web/boot.js`、`scripts/ui/main.gd`、`scripts/ui/title_control.gd`、`scripts/ui/consultation.gd`、`scripts/ui/case_board.gd`、`scripts/ui/web_resource_packs.gd`、`scripts/ui/performance_config.gd` 和 `data/ui/performance.json`。
- 头像和导出期查表涉及 `scripts/people/portrait.gd`、`scripts/ui/shop_front.gd`、`scripts/ui/title_config.gd`、`scripts/ui/web_startup_cache.gd`、`tools/web_startup_cache.gd` 和 `tools/web_build.py`。
- 委托反馈布局涉及 `scripts/ui/commission_panel.gd` 和前述 `scripts/ui/main.gd`。
- 专项验证涉及 `tests/ui/web_performance.gd`、`tests/web/export_check.py` 和 `tests/web/runtime_resources.gd`。文档更新在 `docs/features.md` 和本报告。

## 开门加载卡与标题画面的交接

`3fce3a1` 的真实 Web 导出未通过新增的交接回归。浏览器在收到 Godot 绘制通知后立即移除加载卡，在两次操作之间没有可用于合成游戏画面的浏览器帧。

游戏现在先确定启动界面并等待绘制完成。网页加载层保持在画布上方，收到该通知后继续保留至少一次浏览器绘制机会，再移除加载卡。打开失败时，加载卡继续提供失败提示和重试入口。

- Godot 标题和网页初始化专项分别通过 487 项和 56 项。Web 导出通过 527 项资源和分包检查。
- Chromium 在 1920×1080 下通过标题交接、工坊等待和清理旧缓存后继续存档。使用 1280×720 额外延迟标题交接信号 80 秒，观测到的 16,699 个开门阶段浏览器帧均显示加载卡。该压力轮后续工坊资源等候超时，独立的 1920×1080 轮已通过该路径。
- 5 Mbps 自网页导航起限速。开门后第 1、5、15 秒的实际可见合成帧保存在 `.tools/initperf/title-handoff-compositor/opening-01s.png`、`opening-05s.png`、`opening-15s.png`，三张均显示「正在开门…」和进度条。合成帧由 Chrome 提供时间戳，主线程阻塞时沿用最后一帧。
- 首发加载卡、标题呈现时序和回归分别涉及 `web/boot.js`、`web/shell.html`、`scripts/ui/main.gd` 和 `tests/web/web_startup_acceptance.py`。

## 继续优化开门

本节使用同一台 Windows 主机、本机 Chrome 158.0.8127.37、1920×1080、禁用浏览器缓存、Godot 4.6.3 官方单线程模板和合成音乐。本地每版各两次，5 Mbps 从导航起限速，每版各一次。标题可操作以「新的一天」可点击为准，最长任务统计到前台可接待。

### 复用已校验的面板材质配置

标题、前台及咨询区创建按钮和纸面时，复用配置加载器已经校验的材质数据。每个面板的样式和状态使用同一次资源检查。直接传入的配置仍单独校验，未挂载或缺失纹理仍使用原有回退路径。

| 指标 | 加载卡修复版 `c98af91` | 材质校验去重 |
|---|---:|---:|
| 本地开门至标题，两次 | 10.85 / 12.65 s | 10.83 / 12.01 s |
| 本地开门至前台，两次 | 19.78 / 24.24 s | 20.07 / 22.29 s |
| 本地 20% 至 100%，两次 | 6.61 / 7.78 s | 5.80 / 6.53 s |
| 本地开门至前台最长任务，两次 | 4.14 / 4.71 s | 4.92 / 5.37 s |
| 5 Mbps 开门至标题 | 12.64 s | 12.64 s |
| 5 Mbps 开门至前台 | 21.32 s | 20.97 s |
| 5 Mbps 20% 至 100% | 7.44 s | 6.89 s |
| 5 Mbps 开门至前台最长任务 | 5.12 s | 5.68 s |

界面构建阶段三次均缩短 0.55 至 1.25 秒。首段主线程长任务有跨轮波动。材质专项 23 项、Web 导出资源和分包专项 527 项均通过。记录位于 `.tools/initperf/sprint/baseline-*.json` 与 `.tools/initperf/sprint/materials-*.json`。

### 空前台的预建与刷新

将整个前台移到首次建档后的实验未交付。与 `68d47db` 早期对照相比，5 Mbps 从 20.97 秒升至 27.74 秒。本地两次为 25.59 和 32.76 秒。加载进度 80% 至 100% 约省 2.4 至 3 秒，但首次建档至店规可关闭增加约 3.6 至 5.5 秒。

保留预建前台的缓存，只跳过标题后面无存档时的重复刷新。成功建档或读档后恢复普通刷新。同一早期 Web 函数追踪中，单次空前台刷新占 0.84 秒。新增专项断言通过，已验证标题阶段不执行空刷新，创建存档后仍刷新复用的同一个前台。

| 后段测量 | `68d47db` 紧邻复测 | 跳过空刷新 |
|---|---:|---:|
| 本地开门至标题 | 23.94 s | 23.11 / 20.48 s |
| 本地开门至前台 | 42.36 s | 44.60 / 38.77 s |
| 本地开门至前台最长任务 | 11.17 s | 8.56 / 9.57 s |
| 5 Mbps 开门至标题 | 41.43 s | 21.14 s |
| 5 Mbps 开门至前台 | 70.81 s | 35.53 s |
| 5 Mbps 开门至前台最长任务 | 15.75 s | 8.86 s |

同一个 `68d47db` 导出在前后相同 5 Mbps 配置下测得 20.97 和 70.81 秒，后段总耗时差异无法单独归因到这项改动。新增的初始化专项共 58 项通过、0 失败。Web 导出资源和分包专项 527 项通过。原始数据在 `.tools/initperf/sprint/front-*.json`、`.tools/initperf/sprint/empty-front-*.json` 与 `.tools/initperf/sprint/materials-recheck-*.json`。

### 工坊、课程及练习室脚本按需加载

这三个入口原本延后创建控件，脚本依赖仍随主场景预载。它们现在在各自入口真正使用时读取。静态依赖扫描确认，启动预载路径减少 14 个脚本，共 152,192 字节源文件。正常建档后首次打开工坊、课程和练习室的专项共 7 项通过，Web 导出资源和分包 527 项通过。

| 指标 | `20045be` 交替实测 | 按需读取脚本 |
|---|---:|---:|
| 本地开门至标题 | 28.21 / 22.03 s | 15.95 / 21.08 s |
| 本地开门至前台 | 50.67 / 44.58 s | 35.97 / 39.11 s |
| 本地开门至前台最长任务 | 10.18 / 9.72 s | 6.31 / 9.46 s |
| 本地 Godot `callMain` | 10.16 / 9.70 s | 6.30 / 9.45 s |
| 本地接待首客至咨询区可操作 | 10.20 / 11.05 s | 16.88 / 10.88 s |

两组的开门至前台均减少，第一组的首次咨询区样本增加 6.69 秒，第二组基本持平。候选包限速测得 18.07 秒到标题、28.19 秒到前台，主线程最长 8.46 秒。探针将早期开门长任务定位到官方 Web 加载器的 `callMain`。浏览器调用初始化配置小于 2 ms，核心包复制在 11–25 ms。受本机波动影响，精确的端到端收益需以多次对照为准。原始记录在 `.tools/initperf/sprint/optional-*.json`。

补做的 5 Mbps 紧邻对照为 `20045be` 开门至标题 16.64 s、开门至前台 29.24 s、开门至前台最长任务 7.16 s。脚本按需读取的对应数据为 18.07 s、28.19 s、8.46 s。这组样本的前台更早可操作，标题和最长任务读数上升。

### 固定内容初始化分帧与最终复测

Web 在 Godot 的首个处理帧执行原有固定内容和案例配置校验。主界面显式等待校验结束，再继续原有启动过程。两次本地对照的 `callMain` 缩短 0.77 至 0.87 秒，开门至前台缩短 0.18 至 0.76 秒，标题晚了 1.13 至 1.91 秒。网页初始化专项 58 项通过、0 失败。Web 导出资源和分包 527 项通过。最终 Web 导出还通过 Chromium 开门交接、工坊等待和清理旧缓存后继续存档。1920×1080 标题截图在 `.tools/initperf/sprint/final-startup/title-after-opening.png`。

| 环境与版本 | 开门至标题 | 开门至前台可操作 | 开门至前台最长主线程任务 | 官方加载器 `callMain` |
|---|---:|---:|---:|---:|
| 本地，分帧前 `46da750` | 15.05 s | 29.58 s | 7.22 s | 7.21 s |
| 本地，最终版第 1 轮 | 16.96 s | 28.83 s | 6.46 s | 6.44 s |
| 本地，最终版第 2 轮 | 16.18 s | 29.40 s | 6.36 s | 6.35 s |
| 5 Mbps，分帧前 `46da750` | 18.07 s | 28.19 s | 8.46 s | 8.43 s |
| 5 Mbps，最终版第 1 轮 | 8.57 s | 15.31 s | 3.72 s | 3.72 s |
| 5 Mbps，紧邻复测 `3fce3a1` | 19.25 s | 31.80 s | 8.55 s | 8.54 s |
| 5 Mbps，最终版第 2 轮 | 13.79 s | 22.92 s | 6.34 s | 6.32 s |

旧的 `7000055` 和 `3fce3a1` 原始 5 Mbps 开门至前台分别为 42.77 秒和 22.09 秒。紧邻复测列反映本轮浏览器和本机波动。最终版仍未满足本地最长阻塞 3 秒和前台可操作 15 秒的目标。原始数据在 `.tools/initperf/sprint/staged-*.json` 与 `.tools/initperf/sprint/3fce-recheck-5mbps.json`。

### 尚可优化的路径

- `callMain` 的同步入口仍占最长任务的大部分。继续拆出启动脚本依赖和固定配置处理，优先验证能否缩短首段约 0.5–1.5 秒。估算依据是本轮移走一段配置校验后两次本地最多缩短约 0.87 秒。
- 初次前台和咨询区可合并同一帧的控件尺寸、字体和布局重算。先前函数样本中，按钮登记与字号重算合计超过 2 秒，初步估计可省 0.5–1.5 秒。这些函数相互嵌套。
- 导航到开门按钮可点还有约 88 秒的限速下载。离线 gzip 估算，WASM 与核心包共可少传约 28.7 MB，在 5 Mbps 下对应约 46 秒传输时间。可得收益取决于魔搭当前是否已经压缩这些响应。
