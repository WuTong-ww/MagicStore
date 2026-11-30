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

本地测试音版中，core／world／oracle／music 分别为 32,567,080／8,299,996／16,346,204／68,108 字节。实包资源检查 482／0，分包挂载 16／0；Chrome 实际请求顺序为 core → world → oracle → music，四包均返回 200，标题正常显示。发布保留策略 12／0，覆盖旧站点和哈希分包共存。带授权曲目的导出改用 Vorbis q4，真实曲目试听须由有密钥的一方完成；本地合成测试音只在忽略的构建目录中生成。



## 第 6 步 · 首屏与缓存

首屏使用现有封面的 960×540 WebP 派生图（106,516 字节）。读到前任店主的笔记后仍可查看下载进度。浏览器提前并行请求 WASM 与 core，二者就绪时启用「开门」。点击把游戏推进到标题，直接利用用户手势解锁 AudioContext。首轮官方模板验收的封面为 0.688 秒，改后的精简模板数据见后文。

预览专用 JavaScriptBridge 采样读取 AudioContext、Music 和现有 UI 音效总线、当前曲目、闸门状态和可见控件位置。Chromium 与 Firefox 都能将 AudioContext 切到 running，并在测试音乐下载结束后 1 秒内达到 −60 dB 以上。两者的七场景导航、普通按钮和翻牌音效均有实测记录。Windows Playwright WebKit 27.2 的独立最小页面也没有 AudioContext 构造器，该环境只能验证画面。iPhone 静音键和蓝牙耳机留待实机。

5 Mbps 下从前台点击工坊，等待时仍在前台，世界包挂载后自动进入工坊。单独的故障注入测试注册旧 Service Worker、放入历史 index.pck 和 index.wasm，再重载。已验证旧 Worker 注销、两个历史缓存文件移除、同源无关缓存条目及已创立存档均可访问。Chrome 证据存于 .tools/websize/slow-and-cache/。

按线上相同 Content-Encoding 复测。关闭 HTTPRequest 的二次解压后，gzip 世界包在 5 Mbps 下显示 2.8 / 8.3 MB，并自动进入工坊，页面无错误。清缓存和存档回归再次通过，证据在 .tools/websize/gzip-slow-and-cache/。



## 第 5 步 · Godot 精简 Web 模板

使用 Godot 4.6.3-stable 官方标签，源码提交 35e80b3a8822a9df9be390814b62f44c0a9c69e8。Godot 4.6 Web 编译最低要求 Emscripten 4.0.0，官方同标签 CI 固定 4.0.11。本次沿用 4.0.11，emsdk 提交 d49219d03a41cd12f95a33ba84273c20d41fd350，SCons 4.9.1。[Godot Web 编译文档](https://docs.godotengine.org/en/4.6/engine_details/development/compiling/compiling_for_web.html) · [官方标签 CI](https://raw.githubusercontent.com/godotengine/godot/4.6.3-stable/.github/workflows/web_builds.yml)

在运行脚本、场景、项目设置及着色器扫描后禁用 3D、XR、OpenXR、WebXR、导航、CSG、GridMap、RD 光照烘焙、WebRTC 与多人模块。保留 HTTP、WebP、Vorbis、JavaScriptBridge 和高级文本服务。参数采用单线程 release、size_extra、full LTO。Windows 自定义 Emscripten cache 首轮导入两套头文件，cstddef 最小探针复现失败。统一使用 SDK 内置 cache 后完成编译，耗时 22 分 14 秒。

编辑器的「从项目中检测」停在 scripts/core/daily_loop.gd，取消请求也超时。关闭隔离编辑器后保留已验证的模块裁剪模板。类级扫描没有生成可用配置。Chrome 中精简模板的中文标题、中文新店命名对话框和所有七个场景均可显示。实际项目导出通过 24 项实包检查、482 项资源检查和 16 项分包挂载检查。

| WASM | 原始字节 | gzip 6 | Brotli 5 |
| --- | ---: | ---: | ---: |
| 官方 | 37,700,666 | 9,436,629 | 7,747,498 |
| 模块裁剪 | 22,690,575 | 6,813,615 | 5,768,275 |

模板 ZIP SHA256 为 d2796cab365fe94b5387829c7369d1d41beaaf3b30d943077fc50e4d0ee1ecaf，WASM SHA256 为 8c9aa358c7c7a9eb464034b02ec37918ea894c10ae49d0854d0b459f355cdf76。更新时从已校验的标签构建，将 scripts/dev/toolchain.json 中的 arguments 传给 SCons，生成 bin/godot.web.template_release.wasm32.nothreads.zip。核对 ZIP 和 WASM，再复制 ZIP 到 .tools/templates/web_size_release.zip 并更新锁。Preview CI 按 toolchain.json 的文件哈希恢复该缓存，缺失或模板校验失败时使用官方模板。合并方可以在获准的构建任务中缓存相同路径和键。源码、编译环境及二进制均在 .tools 下。
