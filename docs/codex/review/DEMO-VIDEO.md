# 《零点杂货铺》正式演示视频

源版本为 `origin/codex/round4` 的 `70b7eb9`，包含文字与素材清晰度改动。主片 104 秒，2026-12-01 策划分镜的时间点、字幕位置、取景和抽帧时间记录在 `tools/demo/plan.json`。

## 正式版重现

```powershell
& ./.tools/godot/Godot_v4.6.3-stable_win64_console.exe --headless --path . --import
powershell -NoProfile -ExecutionPolicy Bypass -File tools/demo/record.ps1 -Probe
powershell -NoProfile -ExecutionPolicy Bypass -File tools/demo/record.ps1
python -X utf8 -B tools/demo/edit.py
```

剪辑需使用登记的本地 FFmpeg 7.1 和 `D:/MagicStore/Cozy Tunes/Audio/Music/` 内的 Cozy Tunes 原始 `Evening Harmony.ogg`、`Sheep.ogg`。脚本核对两首原曲的游戏配置与哈希，从原位置读取，两处等功率交叉淡化各 1.2 秒，末尾淡出 2 秒。窗口响度差按 50 ms RMS 统计，翻牌、推理和揭晓的有效音效窗口中位数目标为比背景音乐高 3.5 dB，其余为低 2 dB。

录制与编码均为 1920×1080、30 fps。主片使用 H.264 High、CRF 18、slow、yuv420p 及 256 kb/s AAC，启用 faststart。视频、联系表、关键帧、响度回执、字幕和解码日志位于忽略目录 `.tools/demo/out/`。策划已确认主片。

## 2026-12-01 验收记录

- Movie Maker 通过 196 项检查并完整写入 19 个录制区段。主片 3,120 帧，45,689,797 字节，响度 -16.04 LUFS，真峰值 -1.74 dBTP。
- 翻牌保留 1.35 倍取景。推理近景单独取手记区域。来意、建议和回音使用保全文字的原取景，开场笔记保留整页。S01 当前合入版没有独立紫藤动效层，片头标题采用透明度淡显。
- `shop_ui.gd` 通过 1,457 项，C7 本地素材溯源失败 1 项，生成 22 张截图。
- 交付时在干净的 `70b7eb9` 复现 4 个回归目标的失败。`drawer_defaults.gd` 6 项、`polish_layout.gd` 20 项、`polish_notebook_pages.gd` 2 项、`polish_windows.gd` 25 项。完整回归继续运行后又报告 `story_ui.gd`、`names_ui.gd` 和 `event_notebook_ui.gd` 失败。演示分支的游戏生产脚本、数据、项目设置及回归用例与上游相同。策划已确认主片并放行演示提交。

## 30 秒竖版

```powershell
python -X utf8 -B tools/demo/portrait.py
```

脚本从同一份 Movie Maker 母带读取分镜区段，重新混音和绘制字幕。窗灯亮起与标题落印之后依次是翻牌、推理盖章、次日揭晓，小委托、河边采集、工坊三个快剪，最后是带试玩入口和署名的片尾卡。画面上下为 `#EFE3C8` 纸色，龙藏体字幕字号为横版的 1.4 倍，放在游戏画面下方。

竖版为 1080×1920、30 fps，沿用主片的编码规格。成片 30 秒、900 帧、6,149,017 字节，整片响度 -16.21 LUFS，真峰值 -1.76 dBTP。输出为 `.tools/demo/out/零点杂货铺_演示_30秒竖版_1080x1920.mp4`，同目录包含 `portrait.ass` 和 `portrait_metrics.json`。横版主片的 SHA-256 在制作前后相同。

竖版验收时，完整回归另已报告 `shop_content_ui.gd`、`shop_ui.gd`、`scene_motion.gd`、`item_visuals.gd`、`style_report_ui.gd` 失败。剪辑脚本复用已录制素材，与这些目标的游戏输入无关。

## 720p 试录记录

本节记录 `e12d336` 的试录，命令与素材标记以该提交为准。

并行分支 `codex/r4-demo`。本轮的交付是离线导演、时间标记与剪辑脚本，以及目前界面的 720p 主片试样。正式渲染在清晰度与结局变更合并后重跑。

## 重现

从并行工作区根目录执行。使用项目锁定的 Godot 4.6.3 stable 标准版、Compatibility 渲染器和已导入资源。Movie Maker 启动前需关闭其他 Godot 实例。

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/demo/record.ps1 -Probe
powershell -NoProfile -ExecutionPolicy Bypass -File tools/demo/record.ps1
python -X utf8 -B tools/demo/edit.py
```

`-Probe` 用 720p 原生窗口跳过展示停留，检查真实控件与动作回执。正常录制读取 `plan.json`，在忽略的目录中生成 Movie Maker 专用工程配置和专用用户目录。标题新建流程使用固定的创建动作 ID，保留原有存档校验和事务过程。两种运行都禁用联网对话和生成顾客，试样只录制游戏音效。系统 PATH 无需改动。

本机使用仓库已登记的 `imageio-ffmpeg 0.6.0` Windows wheel，其 SHA256 为 `02fa47c83703c37df6bfe4896aab339013f62bf02c5ebf2dce6da56af04ffc0a`。包内 FFmpeg 版本为 `7.1-essentials_build-www.gyan.dev`，可执行文件 SHA256 为 `2ce797a0f88d7f067180338fb227f7b1928ea727bd9a4d7a1d022f7c52af71a3`。安装位置为 `.tools/demo/venv/`。

## 分镜与剪辑

| 成片时间 | 画面与动作 |
| --- | --- |
| 00:00–00:07 | S01 关灯夜景慢推，约第 4 秒切入亮灯图层。字幕「零点，灯亮了。」 |
| 00:07–00:12 | 叠化至封面 A，两行标题渐显，随后落印。 |
| 00:12–00:17 | 标题入口。「新的一天」打开新店，真实存档完成后进入笔记。 |
| 00:17–00:24 | 第 1 页笔记与锁住的页签。字幕「她留下的笔记，少了最后两页。」 |
| 00:24–00:30 | 晨信、门铃、林照晚来意。字幕「每位客人，都带着一段没说完的故事。」 |
| 00:30–00:38 | 三轮真实提问，剪辑以两倍速播放。 |
| 00:38–00:48 | 三张牌依次翻开，动画半速。字幕「牌只给提示。」 |
| 00:48–00:58 | 材料入格、候选判断、三枚印章。字幕「决定，由你来做。」 |
| 00:58–01:03 | 提交建议，保留林照晚的反应。 |
| 01:03–01:10 | S01 夜景至次晨来信，进入回音页。字幕「第二天，回音会来。」 |
| 01:10–01:28 | 小委托、集市、河边采集、工坊、研习、储物柜、店外转夜。首段字幕「经营、采集、制作、研习……」。 |
| 01:28–01:35 | 店外夜景、标题插画中的雨窗与八音盒特写、锁住的笔记。字幕「五个相连的故事。」 |
| 01:35–01:42 | 封面、两行标题、宣传句、网页入口与制作署名，淡出。 |

`plan.json` 列出每段成片时长、源素材长度与控件定位。导演记录实际绘制帧的起止点和秒数，小委托、工坊和研习另标剪辑起点。小委托在首日接待时拍摄，按镜头 ID 排到成片回音之后。`shots.example.json` 给出标记结构样例。正式版竖片的候选镜头、时长和个别主体中心也已记录在配置。

## 当前界面与正式版待确认

- S01 的正式图层没有可单独调用的紫藤或雨景演出节点。试样使用现有开灯前后和昼夜版本，再切到原有标题插画中的雨窗和八音盒。正式版可确认店外紫藤和雨夜的演出钩子。
- 试样通过实际界面呈现翻牌、盖章和回音。正式版需在清晰度合并后复核近景的主体位置和文字边界。
- 成品通过生产事务入库存。当前储物柜没有单独放入库存的玩家操作，试样使用制造后查看储物柜。
- 试样为音效版。正式音乐混音需使用已授权的本地素材，并复核公开发布范围。
- 正式版 2560×1440、60 fps 源素材、1080p 成片、30 秒竖版及封面帧留待合并后制作。

## 文件与验收

- 每次正常录制生成 `.tools/demo/raw/<运行ID>/main.avi`（MJPEG 与内嵌 PCM 音轨）。`.tools/demo/shots.json` 记录对应源路径和 SHA-256，剪辑时会重新核对。
- 主片、`contact_sheet.jpg`、带时间码的 `main.ass`、`decode.log` 与 `metrics.json` 输出到 `.tools/demo/out/`。
- 并行基线 Quick 单作业通过 4 个目标、521 项检查，失败 0。分镜路径加入后，Quick 计划会回退到 Standard，此次按并行任务的测试约定使用定向验收。
- 工坊至片尾的定向试跑通过 83 项检查，失败 0。片头定向试跑通过 12 项检查，失败 0，验证影片插镜期间标题控件不接收悬停，标题镜头仍可真实创建存档。720p 录制时，导演把工坊原设计画布等比缩入窗口，让底部动作留在画面内。该取景设置随录制进程退出。
- 修订实录完成 20 段，226 项检查通过，失败 0。逐段抽帧复看确认工坊底栏可读、雨窗和八音盒可见、预告的第 3、4 页仍锁定。片头三镜从首版实录取用，避开修订素材中穿过影片图层的标题悬停提示，其余镜头使用修订素材。重现这次合成时追加 `--opening-markers .tools/demo/raw/e2395d601e6245f0a0868f27cedf8b8d/shots.json`。
- 成片为 `.tools/demo/out/零点杂货铺_演示_720p_试样.mp4`，102 秒，1280×720，30 fps，3,060 帧，27,438,887 字节。H.264 High、BT.709 yuv420p 与双声道 AAC 通过完整解码。输出为音效版，响度 −17.56 LUFS，真峰值 −1.63 dBTP。
- `.tools/demo/out/contact_sheet.jpg`（400,048 字节）提供每段抽帧，字幕为 `.tools/demo/out/main.ass`。剪辑日志与测量证据见 `.tools/demo/out/decode.log`、`.tools/demo/out/metrics.json`。
- `shop_ui.gd` 通过 1,454 项、失败 1 项，共生成 22 张截图。C7 素材溯源检查缺少 `assets/_incoming/g4_v3/` 下的 26 张本地源图。运行时大图和小图的 SHA-256、尺寸、透明度与接触区域复核通过，引用文件存在。
- 前台图形验收路径为 `.tools/c-ui-captures/front-1280.png`（1280×720）与 `.tools/c-ui-captures/front-1920.png`（1920×1080）。日志为 `.tools/demo/raw/shop-ui.log`。

## 并行分支说明

相对于 `origin/codex/round4` 的文件清单

- `docs/codex/review/DEMO-VIDEO.md`
- `scenes/dev/demo_director.tscn`
- `tools/demo/demo_director.gd`
- `tools/demo/demo_pointer.gd`
- `tools/demo/edit.py`
- `tools/demo/plan.json`
- `tools/demo/record.ps1`
- `tools/demo/shots.example.json`

清晰度分支的窗口布局、缩放、字号、字体导入、MSDF 与 mipmap 改动会影响真实控件的取景和可点击区域。合并时重跑分镜，重点检查翻牌、推理和嵌入式工坊窗口。若结局分支调整笔记页签、次日来信或回音窗口，复核对应节点名与锁页状态。两边可能交叉验证的实际依赖是导演引用的生产界面与资源，文件层面集中在以上八个新增路径。

`-Standard`、`-Full`（含 `-Test` 别名）和正式导出验收留给合并任务。
