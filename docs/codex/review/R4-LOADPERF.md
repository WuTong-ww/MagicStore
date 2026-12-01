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
