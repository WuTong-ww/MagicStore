# R4 首次进入耗时

## 测量口径

以 `a7bf2a6` 为对照，基线与候选都导出 `modelscope_ai`。从导航开始对 Chrome 限速，视口为 1280×720，使用同一套魔搭 Docker 静态响应处理器，提供 Brotli、gzip 和原文件。冷缓存使用新浏览器上下文，二次进入在同一上下文打开新页面。每档测速两轮。启动计时用无配乐导出，带配乐的开门、音频交接和继续存档另行回归。线上提供的约 40 秒结果另记，本机服务省去了公网延迟和容器唤醒时长。

「开门可点」从导航起计，止于加载卡按钮首次启用。「标题就绪」计到 Godot 首帧完成，浏览器把按钮恢复成「开门」。流式编译的时间窗口跨越 WASM 下载，不能和下载相加。末段耗时是 WASM 响应结束至流式实例化完成。探针记录原始进度分段、Chrome 网络事件与响应头。

## 基线

| 网速与样本 | HTML 完成 | JS 完成 | WASM 下载完成 | core 下载完成 | 编译与实例化末段 | 引擎可启动 | callMain | 开门可点 | 标题就绪 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 10 Mbps 冷 1 | 0.46 s | 0.80 s | 13.23 s | 18.74 s | 0.05 s | 13.29 s | 7.15 s | 18.89 s | 36.85 s |
| 10 Mbps 冷 2 | 0.01 s | 0.33 s | 12.74 s | 18.27 s | 0.05 s | 12.80 s | 5.76 s | 18.41 s | 32.66 s |
| 5 Mbps 冷 1 | 0.03 s | 0.69 s | 25.46 s | 36.39 s | 0.05 s | 25.53 s | 5.48 s | 36.50 s | 53.35 s |
| 5 Mbps 冷 2 | 0.02 s | 0.63 s | 25.36 s | 36.26 s | 0.03 s | 25.40 s | 5.60 s | 36.34 s | 49.86 s |

基线已经走官方 `WebAssembly.instantiateStreaming`。两档网络下载和编译有重叠，最后结束的是 core。基线魔搭服务静态资源没有 `Cache-Control` 或 `ETag`，二次进入仍传输 WASM 与 core。10 Mbps 二次开门分别为 18.42、18.36 秒，5 Mbps 为 36.37、36.86 秒。

基线 10 Mbps 的两轮中，Godot 10%、20%、30%、40%、50%、60%、70%、80%、100% 分别到达 24.19/22.27、25.83/24.00、28.49/26.14、30.81/27.57、31.20/27.80、31.37/27.91、32.33/28.53、33.50/29.75、36.20/32.22 秒。5 Mbps 对应为 39.77/40.05、41.84/41.77、43.91/43.30、45.23/44.79、45.61/45.07、45.74/45.19、46.80/45.73、48.80/46.70、52.46/49.19 秒。0% 由网页外壳设置。标题绘制由首帧信号单独记录。

基线原始证据在 `.tools/firstload/before/timing.json`。core 原文件 15,777,676 字节，Brotli 14,277,751 字节，gzip 14,372,330 字节。WASM Brotli 7,510,532 字节，gzip 9,471,510 字节。

## 基线 core 最大的 30 个文件

字节数来自 PCK 条目目录，为包内原始占用。路径以 Godot 资源源路径展示。

| 序 | 资源 | 基线字节 | 优化后所在包 |
|---:|---|---:|---|
| 1 | `assets/fonts/LXGWWenKai-Regular.ttf` | 2,998,178 | core 保留子集，world 提供完整字库 |
| 2 | `assets/oracle/rws/lovers.webp` | 428,552 | oracle |
| 3 | `assets/ui/material_v3/paper_tag.png` | 414,904 | core |
| 4 | `assets/ui/material_v3/paper_cream.png` | 411,684 | core |
| 5 | `assets/oracle/rws/world.webp` | 392,414 | oracle |
| 6 | `assets/oracle/rws/star.webp` | 385,224 | oracle |
| 7 | `assets/oracle/rws/cups_6.webp` | 382,906 | oracle |
| 8 | `assets/generated_scenes/runtime/v3_final/S02/day/v3r3/C.png` | 357,124 | core |
| 9 | `assets/generated_scenes/runtime/v3_final/S03/day/v3r3_subset/B_all.png` | 331,748 | core |
| 10 | `assets/ui/material_v3/tag_neutral.png` | 318,986 | core |
| 11 | `assets/ui/material_v3/tag_cream.png` | 315,860 | core |
| 12 | `assets/ui/material_v3/tag_lilac.png` | 309,716 | world |
| 13 | `assets/ui/material_v3/tag_blue.png` | 308,886 | world |
| 14 | `assets/ui/title_wood_sign.png` | 276,476 | core |
| 15 | `assets/ui/status_v3/pocket_watch.png` | 268,156 | core |
| 16 | `assets/ui/cover.webp` | 246,594 | core |
| 17 | `assets/generated_scenes/runtime/v3_final/S02/night/v3r3/C.png` | 246,556 | core |
| 18 | `assets/oracle/rws/swords_2.webp` | 242,902 | oracle |
| 19 | `assets/ui/status_v3/money_bag.png` | 232,246 | core |
| 20 | `assets/portraits/npc_lin_hesitant.png` | 226,760 | world |
| 21 | `assets/portraits/npc_lin_relieved.png` | 225,354 | world |
| 22 | `assets/ui/material_v3/red_stamp.png` | 224,466 | core |
| 23 | `assets/portraits/npc_lin_neutral.png` | 222,560 | core |
| 24 | `assets/ui/material_v3/notebook.png` | 218,056 | core |
| 25 | `assets/portraits/v3/v3r1/parts/hair_back/hair_back_10.png` | 211,654 | core |
| 26 | `assets/ui/status_v3/oil_lamp.png` | 207,170 | core |
| 27 | `assets/ui/material_v3/wax_seal.png` | 200,444 | core |
| 28 | `assets/generated_scenes/runtime/v3_final/S03/night/v3r3_subset/B_all.png` | 184,746 | world |
| 29 | `assets/ui/material_v3/paper_lilac.png` | 175,646 | world |
| 30 | `assets/ui/material_v3/paper_blue.png` | 172,700 | world |

## 实现

- 网页外壳保留官方的流式实例化，从首个 HTML 响应预加载 WASM 和 core。启动条件只依赖运行时与 core，就绪即开始下一帧的点灯和引擎预启动。高清加载图与预取音频从启动等待链移出。点击仍按原交接机制解锁浏览器音频，并且只有标题合成后才移除加载卡。
- 魔搭导出只替换官方引擎脚本中的 WASM 请求 URL，命名用 SHA-256 前 20 位。音频工作线程仍走原路径。Docker 对带内容哈希的资源提供 `Cache-Control: public, max-age=31536000, immutable`，对稳定名称提供 `no-cache`。Brotli、gzip 与原文件各有对应的 ETag。服务返回 304 时保留缓存响应头。
- 启动 core 保留标题和第 1 天前台。为保留 world 下载期间的首位预约接待体验，首案白天咨询底图和中性候客头像也保留。其余咨询画面变体、特定纸面样式和完整字体进 world。首次需要翻牌前由已有机制挂载 oracle，所有正面牌图随该包加载。
- 魔搭构建基于现有中文字体生成首屏子集，覆盖导出的脚本和数据文案及 GB2312 一级常用汉字。world 挂载后把完整字库接入回退链。构建在独立目录处理原始字体副本。
- Web 使用轻量启动场景，固定内容和主场景准备分阶段进行。标题和前台脚本在对应阶段加载。柜台与咨询区同一轮尺寸变化合并处理，字体单位复用同一视口换算。针对同一帧多次触发的前台热区和案例步骤带增加回归。
- 加载卡循环显示四页原笔记，约六秒自动换页。点击、键盘激活可翻页，减少动态效果时切换不淡入。矮视口仅在正文区域滚动，进度和开门控制保持可见。

## 本地复测结果

正式比较使用相同的 1280×720 视口、导出变体、无音乐与 Brotli 配置。基线先在 Playwright 新建的临时上下文记录。候选用全新 Chrome 持久配置做冷访问，再在同一个配置里打开新页面测二次进入。两种冷访问都没有可复用的资源。

| 目标 | 基线开门可点 | 优化后开门可点 | 判定 |
|---|---:|---:|---|
| 10 Mbps 冷缓存 ≤ 20 s | 18.65 s | 15.03 / 15.20 s，中位数 15.11 s | 两轮达标 |
| 5 Mbps 冷缓存 ≤ 30 s | 36.42 s | 28.59 / 28.67 s，中位数 28.63 s | 两轮达标 |
| 10 Mbps 二次进入 ≤ 8 s | 18.39 s | 0.79 / 0.98 s，中位数 0.89 s | 两轮达标 |
| 5 Mbps 二次进入 ≤ 8 s | 36.61 s | 0.91 / 0.75 s，中位数 0.83 s | 两轮达标 |

所有表格按累计时间记秒，只有流式窗口、编译尾段和 callMain 是各自的时长。

| 冷缓存样本 | HTML 完成 | JS 完成 | WASM 下载完成 | core 下载完成 | WASM 流式窗口 | 编译尾段 | 引擎实例就绪 | 引擎开始 | callMain | 标题就绪 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 10 Mbps 1 | 0.35 | 0.70 | 13.62 | 14.96 | 12.92 | 0.04 | 13.69 | 15.04 | 4.10 | 27.01 |
| 10 Mbps 2 | 0.05 | 0.43 | 13.86 | 15.15 | 12.56 | 0.05 | 13.95 | 15.21 | 4.65 | 28.12 |
| 5 Mbps 1 | 0.06 | 0.83 | 25.86 | 28.52 | 25.02 | 0.04 | 25.94 | 28.61 | 5.13 | 42.78 |
| 5 Mbps 2 | 0.04 | 0.69 | 26.00 | 28.61 | 25.32 | 0.04 | 26.07 | 28.68 | 5.54 | 41.90 |

候选初始化细分同样按导航起算。预启动场景及固定数据的时间由 Godot 直接打点。下表的 10% 是轻量入口，20% 至 40% 为外壳和界面准备，50% 至 80% 为标题和前台准备，100% 为标题界面构建完成。随后等待浏览器合成。

| 冷缓存样本 | 启动场景 | 固定数据开始与完成 | 主场景加载开始与完成 | 进度点 | 首帧绘制 |
|---|---:|---:|---:|---|---:|
| 10 Mbps 1 | 18.10 | 18.89 / 19.49 | 19.49 / 19.82 | 10% 18.10 / 20% 19.83 / 30% 20.98 / 40% 21.91 / 50% 22.03 / 60% 22.22 / 70% 22.79 / 80% 23.79 / 100% 26.40 | 26.98 |
| 10 Mbps 2 | 18.69 | 19.58 / 20.25 | 20.25 / 20.70 | 10% 18.69 / 20% 20.72 / 30% 21.91 / 40% 22.82 / 50% 22.95 / 60% 23.14 / 70% 23.63 / 80% 24.71 / 100% 27.48 | 28.09 |
| 5 Mbps 1 | 32.54 | 33.45 / 34.18 | 34.19 / 34.63 | 10% 32.54 / 20% 34.64 / 30% 36.32 / 40% 37.48 / 50% 37.61 / 60% 37.81 / 70% 38.34 / 80% 39.49 / 100% 42.10 | 42.75 |
| 5 Mbps 2 | 32.78 | 33.90 / 34.58 | 34.59 / 34.97 | 10% 32.78 / 20% 34.98 / 30% 36.13 / 40% 37.21 / 50% 37.34 / 60% 37.53 / 70% 38.06 / 80% 39.05 / 100% 41.34 | 41.87 |

冷启动四轮的 callMain 中位数从 5.68 秒降至 4.89 秒。候选在 core 下载结束后 60–83 ms 发出引擎启动，固定内容及主场景加载使用后续帧。前台热区和咨询区步骤带的尺寸更新合并由专项断言验证，其独立耗时未用单独构建隔离测量。

暖缓存先让按钮可点，完整标题仍需初始化。四轮标题就绪用时 11.25–26.41 秒。这个范围与开门按钮目标分别报告。

## 传输量与缓存验证

| core | 原文件 | Brotli | gzip |
|---|---:|---:|---:|
| 基线 | 15,777,676 B | 14,277,751 B | 14,372,330 B |
| 优化后 | 10,608,312 B | 9,118,556 B | 9,217,685 B |

Brotli 减少 5,159,195 字节（36.1%）。WASM 的 Brotli 仍为 7,510,532 字节。本地 5 Mbps 下，两项冷启动响应的传输下限约为 26.61 秒。

候选四轮二次访问中，哈希 WASM 和 core 的 Resource Timing 传输均为 0 字节。CDP 记录来源为磁盘缓存。Brotli 响应实测携带一年不可变缓存、编码独立 ETag 和 `Vary: Accept-Encoding`。Docker 的其他内容哈希 PCK 使用同一策略。探针在标题后关闭页面，未把此时仍在下载的可选包计入首屏缓存命中。

Playwright 的临时无痕上下文曾重传同样的资源。Chromium 默认内存缓存总量封顶 50 MiB，每项最多占八分之一，7.51 MB 的 WASM 和 9.12 MB 的 core 均超过这一单项上限。这解释了测试差异，普通持久配置会使用磁盘缓存。[Playwright 浏览器上下文](https://playwright.dev/python/docs/api/class-browsercontext) · [Chromium 内存缓存实现](https://chromium.googlesource.com/chromium/src/+/HEAD/net/disk_cache/memory/mem_backend_impl.cc)

候选原始时序和 HTTP 记录在 `.tools/firstload/final-persistent/timing.json`。探针为 `tests/web/web_firstload_measure.py`，使用发布版压缩命令和本机 Docker 同款 `server.web_app` 静态服务。线上边缘代理的响应头需要已部署创空间的公开地址才能另行核对。

### 同一浏览器配置的基线复查

另用正常 Chrome 持久配置复查 `a7bf2a6`。5 Mbps 冷访问和同配置二次访问分别为 38.46 和 38.83 秒可点，WASM 和 core 两次均完整传输。这一组同时在后台执行验收，单列作缓存对照。原始记录在 `.tools/firstload/before-persistent/timing.json`。Chrome 版本为 158.0.8127.37。

## 回归

- Godot 初始化 62 项、CSS 单位与缩放 80 项、标题入口音频 12 项，全部通过。
- 魔搭正式变体导出、启动缓存、核心资源、运行资源及分包校验全通过，导出资源专项共 539 项。带合成配乐的镜像验收导出通过 550 项。
- Web Python 46 项、Node 10 项和 Docker HTTP 42 项通过。Web Python 覆盖四页切换、手机矮屏、字体和分包。Docker 专项覆盖编码协商、稳定路径重新验证、哈希路径长缓存和条件请求。
- Chromium 实际导出验证开门遮罩交接、world 等候及取消、旧缓存清理后继续已有存档，见 `.tools/firstload/startup-acceptance/state.json`。world 暂缓时仍可接待首客，首案 oracle 挂载后正常翻牌，见 `.tools/firstload/first-oracle/result.json`。
- Chrome 合成音频回归通过。点击后浏览器先播放开场片段，Godot 接续相同曲目且位置继续推进。探针记录声音渲染起点 69.3 ms，输出时钟观察 225.7 ms，交接期间没有低于 -60 dBFS 的间断。原始记录在 `.tools/firstload/opening-audio-acceptance/`。
- 最终导出在 1280×720、1920×1080、1280×529、1276×441、1024×528、844×390 和 667×375 全部通过真实浏览器笔记及 loading 几何检查。暂停 core 下载期间的截图和几何记录在 `.tools/firstload/loading-notes-verified/`，开门后的标题截图在 `.tools/firstload/startup-acceptance/title-after-opening.png`。
