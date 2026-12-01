# 网页瘦身与启动验收

## 第 0 步 · 改前基线

2026-12-01，工作树 D:/MagicStore-websize，分支 codex/r4-websize。git fetch 后与 origin/codex/round4 的差为 0／0，源码在 c5dadf3c140add462f250ded68b35c6a2fb89370，导出回执确认工作树干净。执行：

~~~powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/dev/export-web.ps1 -Variant preview -Attempt websize-before-retry
~~~

这里使用当前默认导出作为基线。它已经应用第三轮的排除及 76 项较大的 PNG 有损导入。-Baseline 开关会撤销这些既有优化，因此选择线上工作流使用的默认模式。该电脑未配置 WEB_AUDIO_KEY，四首授权曲目也未在工作树解出，本地基线无 BGM，音效照常打包。线上同提交带 BGM，单独测量响应头。

首次隔离导入在字体导入时以 0xC0000005 退出。新目录重试后导入、导出、实包冒烟全部通过，实包 16／0，无 Godot 错误。构建及日志在 .tools/r3-web/builds/preview-optimized-websize-before-retry/，首次失败日志在 .tools/r3-web/builds/preview-optimized-websize-before/import.log。

### 本地导出文件

原始大小及离线生成的 gzip 6／Brotli 5 大小均以字节计。完整站点原始 104,490,769 字节，其中分享图和许可证随站点交付。传输量使用下方 Chrome 实测。

| 文件 | 原始 | gzip | Brotli |
| --- | ---: | ---: | ---: |
| .nojekyll | 0 | 20 | 1 |
| build-info.json | 4,180 | 1,655 | 1,505 |
| capsule_1200x630.png | 1,388,799 | 1,388,909 | 1,388,807 |
| favicon-180.png | 13,627 | 13,559 | 13,591 |
| favicon-32.png | 1,780 | 1,803 | 1,784 |
| favicon-512.png | 40,398 | 39,543 | 39,928 |
| index.audio.position.worklet.js | 2,973 | 1,167 | 1,102 |
| index.audio.worklet.js | 7,298 | 2,204 | 2,104 |
| index.html | 4,491 | 2,191 | 1,930 |
| index.js | 315,759 | 78,637 | 74,708 |
| index.pck | 62,687,528 | 60,984,598 | 60,743,679 |
| index.png | 21,443 | 19,338 | 19,636 |
| index.wasm | 37,700,666 | 9,436,629 | 7,747,498 |
| licenses/GODOT-COPYRIGHT.txt | 102,157 | 29,821 | 27,970 |
| licenses/GODOT-LICENSE.txt | 1,169 | 710 | 666 |
| licenses/KENNEY-LICENSE.txt | 574 | 336 | 296 |
| licenses/LongCang-OFL.md | 4,389 | 1,961 | 1,790 |
| licenses/LXGWWenKai-OFL.txt | 5,265 | 2,338 | 2,161 |
| licenses/MidnightNumeric-OFL.txt | 5,171 | 2,292 | 2,117 |
| licenses/third-party.md | 22,249 | 10,260 | 9,283 |
| licenses/ZhiMangXing-OFL.md | 4,396 | 1,971 | 1,799 |
| loading.woff2 | 19,272 | 19,300 | 19,272 |
| loading_1920x1080.webp | 376,764 | 376,897 | 376,769 |
| square_1024.png | 1,759,445 | 1,758,814 | 1,759,453 |
| wheel-focus.js | 976 | 456 | 408 |

### 公开预览响应

对 [同提交的 GitHub Pages 预览](https://wutong-ww.github.io/MagicStore/preview/) 请求 HEAD，发送 Accept-Encoding: gzip, br。下列为源站响应头，四项均返回 200 和 Vary: Accept-Encoding。build-info.json 确认提交 c5dadf3、music_included=true。

| 文件 | Content-Encoding | Content-Length（字节） |
| --- | --- | ---: |
| index.wasm | gzip | 9,575,393 |
| index.pck | gzip | 71,751,059 |
| index.js | gzip | 79,384 |

### Playwright + Chrome 冷启动

测量工具是 tools/web_size_measure.py，依赖 brotli、Pillow、Playwright 和本机 Chrome。导出成功后运行：

~~~powershell
python -B tools/web_size_measure.py .tools/r3-web/builds/preview-optimized-websize-before-retry/output .tools/websize/repeat
~~~

Playwright 1.65.2，Chrome 158.0.8127.37，无头模式，1280×720，SwiftShader WebGL。每轮创建独立浏览器上下文，CDP 禁用 HTTP 缓存，配置 50 Mbps 双向吞吐、0 ms 附加延迟。环回服务提供预压缩 gzip 6 文件和 Cache-Control: no-store。时钟以导航开始为零。封面取 Chromium Element Timing。标题取外壳撤下后的双帧绘制标记，并逐轮核对标题截图。点击取实际在「新的一天」发出鼠标点击的时间，有命名弹窗响应，受截图和自动化开销影响，是可点击时间的上界。传输量为 CDP 已完成网络请求的 encodedDataLength 总和。

| 冷启动 | 封面（秒） | Godot 标题（秒） | 点击生效的点击时刻（秒） | 传输（字节） |
| --- | ---: | ---: | ---: | ---: |
| 1 | 0.744 | 32.100 | 32.873 | 70,943,826 |
| 2 | 0.236 | 25.479 | 26.302 | 70,943,826 |
| 3 | 0.196 | 28.499 | 29.046 | 70,943,826 |
| 中位数 | 0.236 | 28.499 | 29.046 | 70,943,826 |

浏览器三轮均没有 JavaScript 页面异常。Cache Storage 没有缓存名或条目，占用 0 字节。IndexedDB 浏览器估算 73,728 字节，IDBFS 数据库 /userfs/MagicStorePreviewR3 的 FILE_DATA 有 0 条记录。点击只打开命名对话框。外壳禁用 PWA，导出无 Service Worker 脚本或 Web App Manifest，浏览器注册和 controller 都为空。已保留每轮封面、标题、点击结果截图与 timings.json，位于 .tools/websize/before-chrome/chrome-{1,2,3}/。尺寸及全量 PCK 目录表见同级 sizes.json。

首次下载目标差距为 55.94 MB（按 15 MB 计算），标题目标差距为 23.50 秒（按中位数与 5 秒计算）。核心包、字体与 WASM 是接下来的主要体积项。并行分支依任务约定跳过游戏字体子集化。

### PCK 可见资源

从实际导出的 PCK 目录读取，并由 .import remap 归回源路径。目录大小合计的是导入载荷、remap 和原始文件字节，包头、目录和对齐不计入目录小计。字体为 LXGWWenKai-Regular、LongCang-Regular、ZhiMangXing-Regular、MidnightNumeric-Regular。NotoSansSC 已由旧构建排除。黑盒包内无 BGM，标题入店风铃和 UI 音效在 assets/audio/ui。活动场景主要来自 runtime/v3_final，另有 runtime/v2 回退、runtime/title 图层、v2 工坊切片以及历史美术出处。78 张牌面在 assets/oracle/rws。

| 源目录（前 30） | 载荷（字节） |
| --- | ---: |
| assets/fonts | 22,930,780 |
| assets/oracle | 17,614,186 |
| assets/portraits | 5,815,408 |
| assets/ui | 5,474,507 |
| assets/generated_scenes/runtime | 3,168,872 |
| assets/past_lives | 1,745,628 |
| assets/items | 1,400,545 |
| data/cases | 682,617 |
| scripts/divination | 374,252 |
| assets/generated_scenes/v2 | 373,439 |
| assets/generated_scenes/v3_final | 370,764 |
| assets/_legacy | 367,823 |
| scripts/ui | 366,108 |
| assets/audio | 271,081 |
| scripts/people | 264,610 |
| scripts/shop | 211,746 |
| assets | 150,558 |
| data/people | 144,427 |
| data/ui | 108,915 |
| data/shop | 105,937 |
| scripts/providers | 84,785 |
| scripts/core | 82,800 |
| data/oracle | 74,993 |
| scripts/learning | 53,305 |
| data/learning | 46,701 |
| data | 46,313 |
| scripts/story | 40,103 |
| .godot | 35,564 |
| scripts/presentation | 30,236 |
| scripts/save | 27,723 |

| 源资源（前 30） | 导入载荷（字节） | 实包导入格式 |
| --- | ---: | --- |
| assets/fonts/LXGWWenKai-Regular.ttf | 16,374,420 | .fontdata |
| assets/fonts/LongCang-Regular.ttf | 3,651,258 | .fontdata |
| assets/fonts/ZhiMangXing-Regular.ttf | 2,886,549 | .fontdata |
| assets/ui/cover.webp | 1,433,072 | .ctex，WebP 无损 |
| assets/generated_scenes/v2/slices/S05_mortar.png | 373,240 | .ctex，WebP 有损 |
| assets/past_lives/v3/era2.png | 338,272 | .ctex，WebP 有损 |
| assets/_legacy/a2/inventory-atlas-v2.png | 329,284 | .ctex，WebP 有损 |
| assets/past_lives/v3/era3.png | 314,518 | .ctex，WebP 有损 |
| assets/oracle/rws/pentacles_13.webp | 311,952 | .ctex，WebP 无损 |
| assets/portraits/past_life_scene.png | 304,632 | .ctex，WebP 无损 |
| assets/past_lives/v3/era2_native.png | 294,006 | .ctex，WebP 有损 |
| assets/oracle/rws/lovers.webp | 293,684 | .ctex，WebP 无损 |
| assets/oracle/rws/pentacles_10.webp | 292,812 | .ctex，WebP 无损 |
| assets/oracle/rws/empress.webp | 291,476 | .ctex，WebP 无损 |
| assets/oracle/rws/sun.webp | 291,248 | .ctex，WebP 无损 |
| assets/oracle/rws/emperor.webp | 285,572 | .ctex，WebP 无损 |
| assets/past_lives/v3/era1.png | 282,114 | .ctex，WebP 有损 |
| assets/oracle/rws/hierophant.webp | 275,832 | .ctex，WebP 无损 |
| assets/oracle/rws/justice.webp | 274,626 | .ctex，WebP 无损 |
| assets/ui/material_v3/paper_tag.png | 273,082 | .ctex，WebP 有损 |
| assets/oracle/rws/temperance.webp | 272,216 | .ctex，WebP 无损 |
| assets/oracle/rws/pentacles_9.webp | 270,860 | .ctex，WebP 无损 |
| assets/past_lives/v3/era3_native.png | 270,352 | .ctex，WebP 有损 |
| assets/oracle/rws/wheel.webp | 268,532 | .ctex，WebP 无损 |
| assets/generated_scenes/runtime/v3_final/S01/day/v3r3/C.png | 268,428 | .ctex，WebP 有损 |
| assets/oracle/rws/judgement.webp | 267,860 | .ctex，WebP 无损 |
| assets/oracle/rws/world.webp | 265,322 | .ctex，WebP 无损 |
| assets/oracle/rws/wands_13.webp | 263,898 | .ctex，WebP 无损 |
| assets/generated_scenes/runtime/v3_final/S07/day/v3r3_selected/B_all.png | 262,898 | .ctex，WebP 有损 |
| assets/oracle/rws/cups_6.webp | 261,304 | .ctex，WebP 无损 |

导出中的场景源图清单

- assets/generated_scenes/runtime/title/S01_hanging_sign.png
- assets/generated_scenes/runtime/title/S01_tree_canopy.png
- assets/generated_scenes/runtime/title/S01_window_glow.png
- assets/generated_scenes/runtime/v3_final/S01/closed/v3r3/C.png
- assets/generated_scenes/runtime/v3_final/S01/day/v3r3/C.png
- assets/generated_scenes/runtime/v3_final/S01/night/v3r3/C.png
- assets/generated_scenes/runtime/v3_final/S02/day/v3r3/C.png
- assets/generated_scenes/runtime/v3_final/S02/night/v3r3/C.png
- assets/generated_scenes/runtime/v3_final/S03/day/v3r3_subset/B_all.png
- assets/generated_scenes/runtime/v3_final/S03/day/v3r3_subset/layers/sofa_mask.png
- assets/generated_scenes/runtime/v3_final/S03/night/v3r3_subset/B_all.png
- assets/generated_scenes/runtime/v3_final/S03/night/v3r3_subset/layers/sofa_mask.png
- assets/generated_scenes/runtime/v3_final/S04/day_closed/v3r3_subset/B_all.png
- assets/generated_scenes/runtime/v3_final/S04/day_closed/v3r3_subset/layers/door_closed.png
- assets/generated_scenes/runtime/v3_final/S04/day_open/v3r2/C.png
- assets/generated_scenes/runtime/v3_final/S04/night_closed/v3r3_subset/B_all.png
- assets/generated_scenes/runtime/v3_final/S04/night_closed/v3r3_subset/layers/door_closed.png
- assets/generated_scenes/runtime/v3_final/S04/night_open/v3r2/C.png
- assets/generated_scenes/runtime/v3_final/S05/day/v3r2/C.png
- assets/generated_scenes/runtime/v3_final/S05/night/v3r2/C.png
- assets/generated_scenes/runtime/v3_final/S06/day/v3r3/C.png
- assets/generated_scenes/runtime/v3_final/S06/night/v3r3/C.png
- assets/generated_scenes/runtime/v3_final/S07/day/v3r3_selected/B_all.png
- assets/generated_scenes/runtime/v3_final/S07/day/v3r3_selected/layers/water_mask.png
- assets/generated_scenes/runtime/v3_final/S07/night/v3r3_selected/B_all.png
- assets/generated_scenes/runtime/v3_final/S07/night/v3r3_selected/layers/water_mask.png
- assets/generated_scenes/v2/slices/S05_mortar.png
- assets/generated_scenes/v3_final/S02/day/v3r3/C.png
- assets/generated_scenes/v3_final/style_reference.png

## 第 1 步 · 运行时资源排除

导出分析 project.godot、场景、脚本、主题、着色器以及运行时 JSON 路径。库存第 3 版渲染读取物品的 path 和 icon_path，原始图与 reference 字段只用于美术核验。工坊制作配置仍使用 v2 的 S05_mortar.png。公开封面与分享图由 Web 外壳单独交付。原图均留在仓库。

无音乐预览的 PCK 从 62,687,528 字节降到 59,912,252 字节，减少 2,775,276 字节（4.43%）。实包没有 assets/_legacy、封面评审目录、塔罗来源清单或库存风格参考图。场景、JSON 和动态贴图的清单从进入导出的源文件生成，逐项加载实际 PCK。9 个场景、111 个 JSON、360 张贴图，加清单本身，共 481／0。公开实包冒烟 16／0。导出回执位于 .tools/r3-web/builds/preview-optimized-websize-pruned/。

Quick（-Jobs 1）25 个目标通过、0 失败，Godot/Node 共 1,796 项检查、Python 26 项。Standard 与 Full 留给合并任务。



## 第 3 步 · 图片有损导入

运行时场景质量 0.80，标题资产 0.82，主要人物部件 0.90，界面纸张等 0.84。保留场景遮罩及参与程序化上色的眼睛、口型、脸部图的既有无损模式。125 个 .import 只改压缩模式和质量，mipmaps 与源图保持，运行时场景原图最长边为 1,920 px。

实包从 59,912,252 降到 57,211,816 字节，减少 2,700,436 字节（4.51%）。Godot 实包检查 16／0，资源逐项加载 482／0。后者包括已存在于工作树中的后台包配置 JSON。以 Chrome 显示两次导出的实际 WebP 首层图片。四类各三个样本，尺寸一致，Alpha 最大绝对误差均为 0。浅深背景均未观察到人物部件边缘色晕。部分纸纹和场景图比旧行为的 0.78 略大，标题底图从 1,433,072 降至 171,906 字节。样本数据及全幅拼图在 .tools/websize/texture-comparisons/。

左侧为改前，右侧为改后。

![场景贴图对比](web-size/texture-class-1.png)

![人物部件对比](web-size/texture-class-2.png)

![封面及标题贴图对比](web-size/texture-class-3.png)

![界面贴图对比](web-size/texture-class-4.png)

## 第 4 步 · 分批加载

首案五张牌及林照晚的可用表现资源随首包。世界包包含需延后挂载的场景、美术及制作素材，塔罗包包含其余 73 张牌。分包结果逐项比对原 PCK 的相对路径和载荷。文件名含内容哈希。客户端按世界、塔罗、音乐顺序下载，校验 SHA256 后挂载。场景与翻牌可显示当前包进度并在挂载后继续，自动额外重试两次，失败后可手动重试。游戏存档继续使用原 IndexedDB 路径，下载包使用临时文件系统。

本地测试音版中，core／world／oracle／music 分别为 32,567,080／8,299,996／16,346,204／68,108 字节。实包资源检查 482／0，分包挂载 16／0；Chrome 实际请求顺序为 core → world → oracle → music，四包均返回 200，标题正常显示。发布保留策略 12／0，覆盖旧站点和哈希分包共存。第四轮预览的授权曲目导出改用 Vorbis q4，既有正式与第三轮流程仍沿用原编码设置。真实曲目试听须由有密钥的一方完成；本地合成测试音只在忽略的构建目录中生成。



## 第 6 步 · 首屏与缓存

首屏使用现有封面的 960×540 WebP 派生图（106,516 字节）。读到前任店主的笔记后仍可查看下载进度。浏览器提前并行请求 WASM 与 core，二者就绪时启用「开门」。点击把游戏推进到标题，直接利用用户手势解锁 AudioContext。首轮官方模板验收的封面为 0.688 秒，改后的精简模板数据见后文。

预览专用 JavaScriptBridge 采样读取 AudioContext、Music 和现有 UI 音效总线、当前曲目、闸门状态和可见控件位置。Chromium 158 和 Firefox 159 均用本地测试音通过七场景导航和鼠标首案。两者 AudioContext 均进入 running，下载结束后 1 秒内音乐达到 −60 dB。按钮、翻牌、盖章峰值都高于 −60 dB。前台、手账和案件间连续测得原曲进行中的音量和播放位置。三次模拟失败后，在设置内手动重试，第 4 次请求成功。调整音乐和音效到 0.29 与 0.63 后即时生效，重新加载存档仍保持。Windows Playwright WebKit 27.2 的有头和无头最小页面均无 AudioContext、webkitAudioContext 或 OfflineAudioContext。本机 WSL 不可用。需要在有 Web Audio 的 Linux 或 macOS Playwright WebKit 环境完整复验音频。iPhone 静音键和蓝牙耳机留待实机。模块裁剪模板实测音乐阈值时间为 Chromium 940 ms、Firefox 949 ms，两者均用鼠标完成首案，并切换七个场景。音频回执在 .tools/websize/review-audio-retry/audio.json。 统一 JSON 重试配置后重新导出，Chromium 再次通过启动和第 4 次手动重试，回执在 .tools/websize/final-retry-config/audio.json。 [WebKit Windows 构建选项](https://github.com/WebKit/WebKit/blob/main/Source/cmake/OptionsWin.cmake#L77-L80)

5 Mbps 下从前台点击工坊，等待时仍在前台，世界包挂载后自动进入工坊。单独的故障注入测试注册旧 Service Worker、放入历史 index.pck 和 index.wasm，再重载。已验证旧 Worker 注销、两个历史缓存文件移除、同源无关缓存条目及已创立存档均可访问。Chrome 证据存于 .tools/websize/slow-and-cache/。

按线上相同 Content-Encoding 复测。关闭 HTTPRequest 的二次解压后，gzip 世界包在 5 Mbps 下显示 2.8 / 8.3 MB，并自动进入工坊，页面无错误。随后以最终精简模板重新导出，验证等候中点击前台会取消上一次工坊请求，再次点击工坊后只恢复新请求。清缓存和存档回归再次通过，证据在 .tools/websize/gzip-slow-and-cache/ 与 .tools/websize/review-slow/。 使用最终导出另外模拟世界包连续三次 HTTP 503。实际点击纸条上的「重新下载」后第 4 次请求成功，自动进入工坊，浏览器无错误。截图与状态回执在 .tools/websize/failed-world-retry/。

第二案使用 hotfix2_clicks.gd 生成且校验通过的存档，从标题界面正常载入。扣住真实塔罗包请求时点击牌面，纸条显示等待且翻牌数为零。放行后无需再点击，宝剑七牌图出现，翻牌数变为一。同一测试另开一个新游戏并扣住世界包，在世界包仍下载、塔罗包尚未请求时，首案仍能直接翻开一张牌。Chromium 和本机 Windows WebKit 均通过这两项，WebKit 回执的音频状态仍为 unavailable。回执和截图在 .tools/websize/core-oracle-chrome-stable/ 与 .tools/websize/core-oracle-webkit-stable/。可用 tests/web/web_oracle_acceptance.py 传入本地导出、输出目录及该存档，并用 --browser webkit 复跑 WebKit。

模块裁剪模板的 Chromium 画面另做逐景核对。世界包挂载后依次进入店外、柜子、工坊、商店、采集和前台，再从前台请第一位顾客进入咨询室。七张 1280×720 实际画面均有对应背景与可见中文，咨询室显示林照晚肖像与案情。逐图检查未发现缺图或缺字，浏览器记录为零条控制台错误、失败请求或 HTTP 错误。截图和状态回执在 .tools/websize/seven-scene-visual/。



## 第 5 步 · Godot 精简 Web 模板

使用 Godot 4.6.3-stable 官方标签，源码提交 35e80b3a8822a9df9be390814b62f44c0a9c69e8。Godot 4.6 Web 编译最低要求 Emscripten 4.0.0，官方同标签 CI 固定 4.0.11。本次沿用 4.0.11，emsdk 提交 d49219d03a41cd12f95a33ba84273c20d41fd350，SCons 4.9.1。[Godot Web 编译文档](https://docs.godotengine.org/en/4.6/engine_details/development/compiling/compiling_for_web.html) · [官方标签 CI](https://raw.githubusercontent.com/godotengine/godot/4.6.3-stable/.github/workflows/web_builds.yml)

在运行脚本、场景、项目设置及着色器扫描后禁用 3D、XR、OpenXR、WebXR、导航、CSG、GridMap、RD 光照烘焙、WebRTC 与多人模块。保留 HTTP、WebP、Vorbis、JavaScriptBridge 和高级文本服务。参数采用单线程 release、size_extra、full LTO。Windows 自定义 Emscripten cache 首轮导入两套头文件，cstddef 最小探针复现失败。统一使用 SDK 内置 cache 后完成编译，耗时 22 分 14 秒。

Godot 编辑器对实际导出项目执行「从项目中检测」并保存原始配置，列出 191 个可禁用类。复核 282 个脚本、场景、JSON 等文本资源，对照 Godot 原生类文档确认 133 个类及其继承依赖须保留。恢复编辑器判为可禁用但仍被引用的 CheckBox 和 Script，最终配置启用 189 项类排除。构建使用原有模块参数，保留高级文本服务和 MSDF。类级模板增量编译耗时 10 分 34 秒，原始编辑器配置、依赖核对结果及日志存于 .tools/websize/engine/。

| WASM | 原始字节 | gzip 6 | Brotli 5 |
| --- | ---: | ---: | ---: |
| 官方 | 37,700,666 | 9,436,629 | 7,747,498 |
| 模块裁剪 | 22,690,575 | 6,813,615 | 5,768,275 |
| 模块与类裁剪 | 19,161,969 | 5,864,671 | 5,045,740 |

测试音导出通过 24 项实包、482 项资源及 16 项分包挂载检查。Chromium 和 Firefox 各通过六项音频验收，音乐在分包下载后分别于 935 ms 与 897 ms 内达到 −60 dB。Chromium 的一次第二案恢复测试在「开始提问」点击后超时，游戏仍显示该按钮且控制台无错误。相同导出和存档单独复跑通过，Windows WebKit 也通过首案直接翻牌及第二案读档、等包和续翻。最终测试音版本在 Windows WebKit 的音频预检检出 AudioContext 为 undefined，回执在 .tools/websize/class-candidate/audio-webkit/audio.json。5 Mbps 等候、取消、自动进入工坊和清缓存留档通过。Chrome 逐图检查了标题、新建店铺及七个场景的原尺寸画面。状态及截图在 .tools/websize/class-candidate/。

tools/web_engine_classes.gdbuild 保存类排除清单，scripts/dev/toolchain.json 锁定配置、ZIP 和 WASM 的 SHA-256。模板 ZIP 为 3895df47311e8ad7194475f14ba61affa3dba7b77f44b78f50d3fedc0ae16a28，WASM 为 9649654be485bfa19ec2db3b5d44ca0af709e76063afce5128629acd14580fb9。tools/web_rebuild_template.ps1 校验配置和源码，按锁定参数编译，统一 ZIP 的条目顺序与文件时间，输出 ZIP 和 WASM 哈希。不同条目顺序和时间戳的试验得到相同 ZIP，包内引擎文件逐字节一致。以正式脚本重建并复用已有 SCons 目标，ZIP 和 WASM 两项哈希均复现。-VerifyOnly 独立核对也通过，常规导出已确认使用该自编模板。引擎源码、编译环境及二进制均在 .tools 下。

合并后可手动运行 Round4 Pages preview，勾选 template_only 构建并上传 magicstore-web-size-template 产物。两项哈希均匹配时写入缓存。预览构建先恢复缓存，未命中且配置仓库变量 MAGICSTORE_WEB_TEMPLATE_RUN_ID 时，从对应运行号下载已审阅的产物。导出器核对 ZIP 哈希，找不到可用的自编模板时采用官方模板。若独立编译产物的内容不同，先复验新模板，再更新 toolchain.json 和运行号。模板工作流与线上发布留给合并端。

## 改后复测

使用与基线相同的 50 Mbps、独立浏览器上下文和 gzip 6 环回服务器。Playwright 在按钮启用后立即开门。首屏必需传输扣除了世界、塔罗和音乐请求，合计保留实际请求头。全部传输另记首个菜单点击后观测窗口内已完成的后台传输。固有的默认字体按并行任务要求随核心包保留。

| 项目 | 改前 | 改后 |
| --- | ---: | ---: |
| 封面中位数（秒） | 0.236 | 0.144 |
| Godot 标题中位数（秒） | 28.499 | 13.637 |
| 首个点击成功时刻中位数（秒） | 29.046 | 14.086 |
| 首屏必需传输（字节） | 70,943,826 | 37,607,829 |
| 全部传输中位数（字节） | 70,943,826 | 37,607,829 |
| 整站原始文件（字节） | 104,490,769 | 80,564,898 |
| Cache Storage（字节） | 0 | 0 |
| IndexedDB 浏览器估算（字节） | 73,728 | 73,728 |
| IDBFS 文件记录 | 0 | 0 |
| 已注册 Service Worker | 0 | 0 |

三次冷启动均可从标题正常点击。封面低于 1 秒。标题距离 5 秒目标仍差约 8.64 秒，首屏传输距离 15 MB 仍差约 22.61 MB。核心包 gzip 约 31.11 MB，四套字体导入载荷约 22.93 MB，精简 WASM gzip 约 5.86 MB。合并清晰度改动后优先验证字体子集覆盖和中文排版，再重测首包与标题。改前采样时线上对应基线提交。并行分支推送后只读核查，线上构建仍为清晰度提交 3108b4c，公开元数据未列出哈希分包。改后线上复测留给合并发布。本地冷启动的三次截图与回执在 .tools/websize/class-final-50Mbps/。

### 改后站点文件

| 文件 | 原始字节 | gzip 6 | Brotli 5 |
| --- | ---: | ---: | ---: |
| .nojekyll | 0 | 20 | 1 |
| boot.js | 5,411 | 1,952 | 1,819 |
| build-info.json | 5,580 | 2,035 | 1,861 |
| capsule_1200x630.png | 1,388,799 | 1,388,909 | 1,388,807 |
| core-4e5a5017d2b0e0dd81b7.pck | 32,571,472 | 31,112,968 | 31,039,624 |
| favicon-180.png | 13,627 | 13,559 | 13,591 |
| favicon-32.png | 1,780 | 1,803 | 1,784 |
| favicon-512.png | 40,398 | 39,543 | 39,928 |
| index.audio.position.worklet.js | 2,973 | 1,167 | 1,102 |
| index.audio.worklet.js | 7,298 | 2,204 | 2,104 |
| index.html | 4,300 | 2,130 | 1,901 |
| index.js | 279,363 | 72,050 | 68,687 |
| index.png | 21,443 | 19,338 | 19,636 |
| index.wasm | 19,161,969 | 5,864,671 | 5,045,740 |
| licenses/GODOT-COPYRIGHT.txt | 102,157 | 29,821 | 27,970 |
| licenses/GODOT-LICENSE.txt | 1,169 | 710 | 666 |
| licenses/KENNEY-LICENSE.txt | 574 | 336 | 296 |
| licenses/LXGWWenKai-OFL.txt | 5,265 | 2,338 | 2,161 |
| licenses/LongCang-OFL.md | 4,389 | 1,961 | 1,790 |
| licenses/MidnightNumeric-OFL.txt | 5,171 | 2,292 | 2,117 |
| licenses/ZhiMangXing-OFL.md | 4,396 | 1,971 | 1,799 |
| licenses/third-party.md | 22,879 | 10,576 | 9,569 |
| loading-small.webp | 106,516 | 106,569 | 106,521 |
| loading.woff2 | 24,584 | 24,612 | 24,583 |
| loading_1920x1080.webp | 376,764 | 376,897 | 376,769 |
| oracle-d1a2d52c389c56e8c876.pck | 16,346,204 | 16,322,040 | 16,323,765 |
| square_1024.png | 1,759,445 | 1,758,814 | 1,759,453 |
| wheel-focus.js | 976 | 456 | 408 |
| world-9476f3427024b305090a.pck | 8,299,996 | 8,111,359 | 8,110,323 |

### 改后 PCK 目录与最大资源

核心包、世界包、塔罗包的完整路径、目录小计和压缩尺寸见 .tools/websize/class-final-50Mbps/sizes.json。字体和首案牌面随核心包，其余 73 张塔罗牌随塔罗包；工坊、商店、柜子、店外和采集资源在世界包。实测构建为无音乐版本。改前改后的音乐差异另见本地合成测试音验收。

| 归属包 | 源目录（按每包载荷顺序） | 字节 |
| --- | --- | ---: |
| core | assets/fonts | 22,930,780 |
| core | assets/ui | 3,461,793 |
| core | assets/oracle | 1,238,049 |
| core | assets/generated_scenes/runtime | 911,566 |
| core | assets/portraits | 813,247 |
| core | data/cases | 682,617 |
| core | scripts/ui | 377,849 |
| core | scripts/divination | 374,252 |
| core | assets/audio | 271,081 |
| core | scripts/people | 264,610 |
| core | scripts/shop | 211,746 |
| core | data/people | 144,427 |
| core | data/ui | 109,198 |
| core | data/shop | 104,436 |
| core | scripts/providers | 84,785 |
| core | scripts/core | 82,800 |
| core | data/oracle | 74,993 |
| core | scripts/learning | 53,305 |
| core | data/learning | 46,701 |
| core | data | 46,313 |
| core | scripts/story | 40,103 |
| core | .godot | 34,272 |
| core | scripts/presentation | 30,236 |
| core | scripts/save | 27,723 |
| core | data/story | 24,228 |
| core | scripts/audio | 21,882 |
| core | data/past_lives | 11,736 |
| core | data/divination | 11,310 |
| core | assets | 8,644 |
| core | shaders | 7,483 |
| oracle | assets/oracle | 16,331,018 |
| world | assets/generated_scenes/runtime | 3,077,614 |
| world | assets/portraits | 2,439,305 |
| world | assets/items | 1,400,545 |
| world | assets/past_lives | 935,482 |
| world | assets/generated_scenes/v2 | 390,903 |
| world | .godot/exported | 4,545 |
| world | scenes/shop | 505 |

| 归属包 | 源资源（合计前 30） | 载荷字节 | 导入格式 |
| --- | --- | ---: | --- |
| core | assets/fonts/LXGWWenKai-Regular.ttf | 16,374,420 | .fontdata |
| core | assets/fonts/LongCang-Regular.ttf | 3,651,258 | .fontdata |
| core | assets/fonts/ZhiMangXing-Regular.ttf | 2,886,549 | .fontdata |
| world | assets/generated_scenes/v2/slices/S05_mortar.png | 390,704 | .ctex，WebP 有损 |
| world | assets/past_lives/v3/era2.png | 338,272 | .ctex，WebP 有损 |
| core | assets/ui/material_v3/paper_tag.png | 316,232 | .ctex，WebP 有损 |
| world | assets/past_lives/v3/era3.png | 314,518 | .ctex，WebP 有损 |
| oracle | assets/oracle/rws/pentacles_13.webp | 311,952 | .ctex，WebP 无损 |
| core | assets/ui/material_v3/paper_cream.png | 300,666 | .ctex，WebP 有损 |
| world | assets/generated_scenes/runtime/v3_final/S07/day/v3r3_selected/layers/water_mask.png | 294,616 | .ctex，WebP 无损 |
| core | assets/oracle/rws/lovers.webp | 293,684 | .ctex，WebP 无损 |
| oracle | assets/oracle/rws/pentacles_10.webp | 292,812 | .ctex，WebP 无损 |
| world | assets/generated_scenes/runtime/v3_final/S01/day/v3r3/C.png | 291,748 | .ctex，WebP 有损 |
| oracle | assets/oracle/rws/empress.webp | 291,476 | .ctex，WebP 无损 |
| oracle | assets/oracle/rws/sun.webp | 291,248 | .ctex，WebP 无损 |
| world | assets/generated_scenes/runtime/v3_final/S07/day/v3r3_selected/B_all.png | 287,656 | .ctex，WebP 有损 |
| oracle | assets/oracle/rws/emperor.webp | 285,572 | .ctex，WebP 无损 |
| world | assets/past_lives/v3/era1.png | 282,114 | .ctex，WebP 有损 |
| oracle | assets/oracle/rws/hierophant.webp | 275,832 | .ctex，WebP 无损 |
| oracle | assets/oracle/rws/justice.webp | 274,626 | .ctex，WebP 无损 |
| oracle | assets/oracle/rws/temperance.webp | 272,216 | .ctex，WebP 无损 |
| oracle | assets/oracle/rws/pentacles_9.webp | 270,860 | .ctex，WebP 无损 |
| oracle | assets/oracle/rws/wheel.webp | 268,532 | .ctex，WebP 无损 |
| oracle | assets/oracle/rws/judgement.webp | 267,860 | .ctex，WebP 无损 |
| core | assets/oracle/rws/world.webp | 265,322 | .ctex，WebP 无损 |
| oracle | assets/oracle/rws/wands_13.webp | 263,898 | .ctex，WebP 无损 |
| world | assets/generated_scenes/runtime/v3_final/S06/day/v3r3/C.png | 263,228 | .ctex，WebP 有损 |
| core | assets/oracle/rws/cups_6.webp | 261,304 | .ctex，WebP 无损 |
| oracle | assets/oracle/rws/pentacles_14.webp | 259,510 | .ctex，WebP 无损 |
| oracle | assets/oracle/rws/wands_14.webp | 259,314 | .ctex，WebP 无损 |

### 定向回归

- 串行 Quick 选择 105 个目标，执行 87 个，86 通过、1 失败，因首错停止而余 18 个。已执行包括原生首案点击、音频生命周期、标题、Pages 保留策略和滚轮。共记录 5,645 项 Godot／Node 检查与 514 项 Python 测试。首败的 tests/art 共 349 个用例，原环境 Pillow 9.4.0 对 alpha_only 不兼容，另有一个仍按旧 Web 封面文件清单和空引用集断言的用例。已更新封面断言，并使用本工作区的 Pillow 11.3.0 通过封面专项 8／0。首轮回执在 .tools/test-runs/test_0ac9033b754f4cdab3f87ddc62c7ed93/summary.json。
- 兼容环境中的美术组复跑 349／0，正式美术清单、Alpha 检查、原生音效、塔罗牌面与两组肖像定向测试均通过。音效分析补齐工作区内的 pyloudnorm、soundfile 等依赖后 3／0。原回执、美术复跑日志和独立音效回执均保存在 .tools/test-runs/。 早期补跑曾与另一工作区的 Godot 短暂重叠，终止本方补跑后改为每个目标等引擎空闲再启动。
- 计入两次补跑及独立音效复验，Quick 原选 105 个目标全部执行，最终 103 通过、2 失败。牌面测试 15 项中有 2 项布局失败，分别是卡牌高度与牌示位置。长文本测试 15,076 项中有 70 项失败，均为已有 CardClueStrip 文本区域。实际失败回执在 .tools/test-runs/websize-quick-gated/summary.json。 已在改前 c5dadf3 快照复现两条牌面断言，快照使用同一测试脚本与改前 UI 文件。对照日志在 .tools/websize/base-card-faces/card-faces.log。 同一改前快照的长文本审计为 15,062 项、70 项失败，失败行及出现次数与本分支逐条一致。对照日志在 .tools/websize/base-card-faces/no-clipped-text.log。
- Godot 图形测试 shop_ui.gd 共执行 1,455 项，1 项失败，生成 22 张图。唯一失败为 C7 原图出处核验，当前机器缺少 assets/_incoming/g4_v3/ 的 26 张核验源图。保留现有美术内容。1280×720 和 1920×1080 截图在 .tools/c-ui-captures/。
- Web 定向检查通过 Python 28 项、Node 滚轮 19 项。精简模板无音乐版实包冒烟 16／0、资源加载 482／0、分包挂载 13／0。 最终精简模板测试音版为实包冒烟 24／0、资源加载 482／0、分包挂载 16／0。

## 并行分支说明

本分支从 c5dadf3 开始，以最新拉取的 origin/codex/round4（70b7eb9）比较。下面是分支改动的清单，共 167 个文件。清晰度工作保留给第一台电脑统一合并。

- 清晰度同时改到 125 个贴图 .import。以本分支的压缩模式和质量配合清晰度分支的 mipmaps，保留其 MSDF 与字体导入设置。scripts/ui/main.gd 与 scripts/ui/case_board.gd 同时包含两边改动，合并时保留清晰度的布局、字号和倍率，以及本分支的分包等候、失效请求和塔罗按需加载。docs/features.md 与 tests/suites/map.json 合并两边新增内容。
- 结局分支若改动 main.gd 或新增结局入口，合并时一并核对存档切换、场景恢复及结局资源归包。Web 分支没有直接改动 data/story 或结局页。合并后复查 tools/web_engine_classes.gdbuild 所禁用的类型，覆盖结局新场景和清晰度新增的控件。对运行时以动态路径载入的新图逐项检查归包。
- 本分支留给合并端的验证包括 Standard、Full（含 -Test）、在线改后复测、清晰度和结局合并回归，以及在音频可用的 WebKit、iPhone 静音键和蓝牙耳机上的测试。有授权音乐密钥时试听正式曲目，补齐来源素材后重测 Shop UI 的 C7 项。

`git diff --name-only origin/codex/round4...HEAD`

```text
.github/workflows/round4-pages.yml
assets/generated_scenes/runtime/title/S01_hanging_sign.png.import
assets/generated_scenes/runtime/title/S01_tree_canopy.png.import
assets/generated_scenes/runtime/title/S01_window_glow.png.import
assets/generated_scenes/runtime/v3_final/S01/closed/v3r3/C.png.import
assets/generated_scenes/runtime/v3_final/S01/day/v3r3/C.png.import
assets/generated_scenes/runtime/v3_final/S01/night/v3r3/C.png.import
assets/generated_scenes/runtime/v3_final/S02/day/v3r3/C.png.import
assets/generated_scenes/runtime/v3_final/S02/night/v3r3/C.png.import
assets/generated_scenes/runtime/v3_final/S03/day/v3r3_subset/B_all.png.import
assets/generated_scenes/runtime/v3_final/S03/night/v3r3_subset/B_all.png.import
assets/generated_scenes/runtime/v3_final/S04/day_closed/v3r3_subset/B_all.png.import
assets/generated_scenes/runtime/v3_final/S04/day_closed/v3r3_subset/layers/door_closed.png.import
assets/generated_scenes/runtime/v3_final/S04/day_open/v3r2/C.png.import
assets/generated_scenes/runtime/v3_final/S04/night_closed/v3r3_subset/B_all.png.import
assets/generated_scenes/runtime/v3_final/S04/night_closed/v3r3_subset/layers/door_closed.png.import
assets/generated_scenes/runtime/v3_final/S04/night_open/v3r2/C.png.import
assets/generated_scenes/runtime/v3_final/S05/day/v3r2/C.png.import
assets/generated_scenes/runtime/v3_final/S05/night/v3r2/C.png.import
assets/generated_scenes/runtime/v3_final/S06/day/v3r3/C.png.import
assets/generated_scenes/runtime/v3_final/S06/night/v3r3/C.png.import
assets/generated_scenes/runtime/v3_final/S07/day/v3r3_selected/B_all.png.import
assets/generated_scenes/runtime/v3_final/S07/night/v3r3_selected/B_all.png.import
assets/generated_scenes/v2/slices/S05_mortar.png.import
assets/portraits/npc_lin_hesitant.png.import
assets/portraits/npc_lin_neutral.png.import
assets/portraits/npc_lin_relieved.png.import
assets/portraits/past_life_scene.png.import
assets/portraits/r4/headphones-face_01.png.import
assets/portraits/r4/headphones-face_02.png.import
assets/portraits/r4/headphones-face_03.png.import
assets/portraits/r4/headphones-face_04.png.import
assets/portraits/r4/headphones-face_05.png.import
assets/portraits/r4/headphones-face_06.png.import
assets/portraits/r4/scarf-back.png.import
assets/portraits/r4/scarf-front.png.import
assets/portraits/v3/v3r1/parts/accessory/accessory_01.png.import
assets/portraits/v3/v3r1/parts/accessory/accessory_02.png.import
assets/portraits/v3/v3r1/parts/accessory/accessory_03.png.import
assets/portraits/v3/v3r1/parts/accessory/accessory_04.png.import
assets/portraits/v3/v3r1/parts/accessory/accessory_05.png.import
assets/portraits/v3/v3r1/parts/accessory/accessory_06.png.import
assets/portraits/v3/v3r1/parts/accessory/accessory_07.png.import
assets/portraits/v3/v3r1/parts/accessory/accessory_08.png.import
assets/portraits/v3/v3r1/parts/accessory/accessory_09.png.import
assets/portraits/v3/v3r1/parts/accessory/accessory_10.png.import
assets/portraits/v3/v3r1/parts/accessory/accessory_11.png.import
assets/portraits/v3/v3r1/parts/accessory/accessory_12.png.import
assets/portraits/v3/v3r1/parts/accessory/accessory_13.png.import
assets/portraits/v3/v3r1/parts/accessory/accessory_14.png.import
assets/portraits/v3/v3r1/parts/body/body_01.png.import
assets/portraits/v3/v3r1/parts/brows_expr/brows_01.png.import
assets/portraits/v3/v3r1/parts/brows_expr/brows_02.png.import
assets/portraits/v3/v3r1/parts/brows_expr/brows_03.png.import
assets/portraits/v3/v3r1/parts/brows_expr/brows_04.png.import
assets/portraits/v3/v3r1/parts/brows_expr/brows_05.png.import
assets/portraits/v3/v3r1/parts/brows_expr/brows_06.png.import
assets/portraits/v3/v3r1/parts/features/features_adult.png.import
assets/portraits/v3/v3r1/parts/features/features_elder.png.import
assets/portraits/v3/v3r1/parts/features/features_middle.png.import
assets/portraits/v3/v3r1/parts/features/features_teen.png.import
assets/portraits/v3/v3r1/parts/hair_back/hair_back_01.png.import
assets/portraits/v3/v3r1/parts/hair_back/hair_back_02.png.import
assets/portraits/v3/v3r1/parts/hair_back/hair_back_03.png.import
assets/portraits/v3/v3r1/parts/hair_back/hair_back_04.png.import
assets/portraits/v3/v3r1/parts/hair_back/hair_back_05.png.import
assets/portraits/v3/v3r1/parts/hair_back/hair_back_06.png.import
assets/portraits/v3/v3r1/parts/hair_back/hair_back_07.png.import
assets/portraits/v3/v3r1/parts/hair_back/hair_back_08.png.import
assets/portraits/v3/v3r1/parts/hair_back/hair_back_09.png.import
assets/portraits/v3/v3r1/parts/hair_back/hair_back_10.png.import
assets/portraits/v3/v3r1/parts/hair_front/hair_front_01.png.import
assets/portraits/v3/v3r1/parts/hair_front/hair_front_02.png.import
assets/portraits/v3/v3r1/parts/hair_front/hair_front_03.png.import
assets/portraits/v3/v3r1/parts/hair_front/hair_front_04.png.import
assets/portraits/v3/v3r1/parts/hair_front/hair_front_05.png.import
assets/portraits/v3/v3r1/parts/hair_front/hair_front_06.png.import
assets/portraits/v3/v3r1/parts/hair_front/hair_front_07.png.import
assets/portraits/v3/v3r1/parts/hair_front/hair_front_08.png.import
assets/portraits/v3/v3r1/parts/hair_front/hair_front_09.png.import
assets/portraits/v3/v3r1/parts/hair_front/hair_front_10.png.import
assets/portraits/v3/v3r1/parts/hair_front/hair_front_11.png.import
assets/portraits/v3/v3r1/parts/hair_front/hair_front_12.png.import
assets/portraits/v3/v3r1/parts/outfit/outfit_01.png.import
assets/portraits/v3/v3r1/parts/outfit/outfit_02.png.import
assets/portraits/v3/v3r1/parts/outfit/outfit_03.png.import
assets/portraits/v3/v3r1/parts/outfit/outfit_04.png.import
assets/portraits/v3/v3r1/parts/outfit/outfit_05.png.import
assets/portraits/v3/v3r1/parts/outfit/outfit_06.png.import
assets/portraits/v3/v3r1/parts/outfit/outfit_07.png.import
assets/portraits/v3/v3r1/parts/outfit/outfit_08.png.import
assets/portraits/v3/v3r1/parts/outfit/outfit_09.png.import
assets/portraits/v3/v3r1/parts/outfit/outfit_10.png.import
assets/portraits/v3/v3r1/parts/outfit/outfit_11.png.import
assets/portraits/v3/v3r1/parts/outfit/outfit_12.png.import
assets/portraits/v3/v3r1/parts/outfit/outfit_13.png.import
assets/portraits/v3/v3r1/parts/outfit/outfit_14.png.import
assets/portraits/v3/v3r1/parts/outfit/outfit_15.png.import
assets/portraits/v3/v3r1/parts/outfit/outfit_16.png.import
assets/ui/astrology_wheel.png.import
assets/ui/bagua_board.png.import
assets/ui/cover.webp.import
assets/ui/lenormand_symbols.png.import
assets/ui/material_v3/letter.png.import
assets/ui/material_v3/notebook.png.import
assets/ui/material_v3/paper_blue.png.import
assets/ui/material_v3/paper_cream.png.import
assets/ui/material_v3/paper_lilac.png.import
assets/ui/material_v3/paper_tag.png.import
assets/ui/material_v3/red_stamp.png.import
assets/ui/material_v3/tag_blue.png.import
assets/ui/material_v3/tag_cream.png.import
assets/ui/material_v3/tag_lilac.png.import
assets/ui/material_v3/tag_neutral.png.import
assets/ui/material_v3/vine.png.import
assets/ui/material_v3/wax_seal.png.import
assets/ui/status_v3/money_bag.png.import
assets/ui/status_v3/oil_lamp.png.import
assets/ui/status_v3/pocket_watch.png.import
assets/ui/tarot_hermit.png.import
assets/ui/tarot_sample_triptych.png.import
assets/ui/tarot_star.png.import
assets/ui/tarot_temperance.png.import
assets/ui/title_leaf.png.import
assets/ui/title_wood_sign.png.import
assets/ui/xiaoliu_grid.png.import
data/ui/web_packs.json
docs/codex/review/WEB-SIZE.md
docs/codex/review/web-size/texture-class-1.png
docs/codex/review/web-size/texture-class-2.png
docs/codex/review/web-size/texture-class-3.png
docs/codex/review/web-size/texture-class-4.png
docs/features.md
docs/third-party.md
scripts/audio/shop_audio.gd
scripts/dev/export-web.ps1
scripts/dev/toolchain.json
scripts/ui/case_board.gd
scripts/ui/main.gd
scripts/ui/web_preview_probe.gd
scripts/ui/web_preview_probe.gd.uid
scripts/ui/web_resource_packs.gd
scripts/ui/web_resource_packs.gd.uid
tests/art/test_cover_integration.py
tests/suites/map.json
tests/web/build_policy.py
tests/web/deferred_packs.gd
tests/web/export_check.py
tests/web/runtime_resources.gd
tests/web/web_audio_acceptance.py
tests/web/web_oracle_acceptance.py
tests/web/web_startup_acceptance.py
tools/merge_pages.py
tools/web_build.py
tools/web_cover.py
tools/web_engine_classes.gdbuild
tools/web_engine_template.py
tools/web_pack_music.py
tools/web_pack_split.py
tools/web_rebuild_template.ps1
tools/web_size_measure.py
tools/web_texture_compare.py
web/boot.js
web/copy.json
web/cover-thumbnail.json
web/loading-small.webp
web/shell.html
```
