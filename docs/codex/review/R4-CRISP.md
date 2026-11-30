# R4-CRISP：文字清晰度与统一界面倍率

日期：2026-11-30。分支：`codex/round4`。改前起点：`c5dadf3c140add462f250ded68b35c6a2fb89370`。

## 第 0 步

- [x] 工作区干净，无需 stash；fetch、checkout `codex/round4`、pull `--ff-only` 已完成。
- [x] 建立审阅记录，完整读取本轮目标。
- [x] 浏览器改前 12 张：前台、提问、推理，四组 CSS／DPR：1024×528／1.5、1280×720／1.5、1366×768／1、1920×1080／1。
- [x] 逐处记录文字分支的非单位缩放，区分纸纹、印章图片、牌面等装饰。

## 目标与实施顺序

1. 先完成改前浏览器取证和首屏性能测量，再修改字体导入。正文 MSDF 使用 range 8、size 48、关闭 mipmaps；书法字体逐项检查边缘。保持描边与阴影观感，独立提交 `[R4-CRISP] 界面字体启用 MSDF`。
2. `ViewportMetrics` 统一计算并缓存 `ui_scale = clamp(可见 CSS 高度 / 720, 1.0, 1.5)`，窗口尺寸不变时复用。宽度不参与倍率；矮视窗继续使用紧凑布局。
3. 文字节点及其祖先的全局缩放保持 1（容差 0.001）。设计尺寸与字号直接乘 `ui_scale / css_per_local_unit`；字号取整并保持 CSS 最小字号。位置和尺寸按实际物理像素对齐。纯装饰继续允许缩放，并核对 mipmaps 与 linear_mipmap。
4. 顶栏、导航、前台手账、案件与来客面板随同一倍率排版。两个指定全屏组合的前台手账宽度为视口 70–78%，案件主要内容高度为 65–75%。
5. 四组尺寸的实际文字变换、裁切、换行与密度检查；改后 12 张与同区域 200% 对比图。运行分级验证，完整记录数字及已知问题；更新功能文档。
6. 提交 `[R4-CRISP] 统一界面倍率，文字不再用变换放大`，普通推送 `codex/round4`；等待预览，在浏览器窗口与全屏核对。

不修改 main、剧情、存档或 schema；不重新生成美术，不强推，不删除分支。上一任务留下的旧卡牌断言失败作为当前起点事实记录，不冒充本轮测试通过。

## 改前缩放清单

静态清单以起点 `c5dadf3` 行号为准，共 41 处公共布局调用，其中 36 处包含文字。局部 Label.scale=1 仍会继承祖先缩放，现有 `material_effective_css_scale` 也不是全局单位变换的证明。

| 文件 | 必须取消的文字分支缩放位置 |
|---|---|
| `scripts/ui/responsive_layout.gd` | 12、20–25：返回 factor/css_per_local_unit，并将父逆变换写入 node.scale；嵌入 Window 的 51–65 行也须检查画布栅格化与 content_scale 路径。 |
| `scripts/ui/case_board.gd` | 339 canvas；362 cards_row；364 utility_buttons；878／932 paper；889／941 drawer_toggle；1053 speech_panel；1054 reaction_panel。778／787 及 826–827 翻牌 Tween 的 target 是带牌名／牌示的 Button，不是单独图片；805–809 飞行纸片同样带字。 |
| `scripts/ui/case_flow.gd` | 410 stack；420 page；426 paper；431 drawer_toggle；435 speech_panel；436 reaction_panel；439 question_scroll；446 cards_row；453 portrait。 |
| `scripts/ui/case_card_zoom.gd` | 51 self，包含说明 RichTextLabel 和缺图牌名。 |
| `scripts/ui/commission_panel.gd` | 306 paper；309 chat_return。 |
| `scripts/ui/consultation.gd` | 379 dialogue_panel；388／903 drawer_panel；391／907 drawer_toggle；408 guest_portrait。 |
| `scripts/ui/main.gd` | 1116 notice_paper；1744 shell_header；1754 shell_dock。 |
| `scripts/ui/paper_drawer.gd` | 299 panel；318 bookmark；332 notification_panel。 |
| `scripts/ui/shop_front.gd` | 440 primary_paper，类型为带字 Button。 |
| `scripts/ui/title_control.gd` | 415 safe_ui_root，包含动态标题、菜单与 CoverSeal 的 Label；420 新店／笔记面板；423 制作名单。 |
| `scripts/shop/shelf_view.gd` | 370 NativeShelf：194–196 的 QuantityTag/QuantityText 在商品 pivot 下，302–304 的 HoverName/NameText 也在这个缩放根下。 |

肖像不是无字例外：`scripts/people/portrait.gd:193–205` 始终创建 PortraitArtStatus Label，仅按缺图情况隐藏。`scene_visual.gd:366–405` 自身使用 position/size，但其根下同时有热点 Button、HotspotLabel 与货架，不能对 SceneArtwork 整体放大。热点字号在 436 行直接读 JSON，也须统一换算。

允许保留的纯装饰调用：`case_board.gd:882/935` 背景；`case_flow.gd:454` 箭头；`paper_drawer.gd:309/336` 背景与红点。直接装饰缩放：`shelf_view.gd:189/244` Sprite/阴影；`scene_motion.gd:464–465/478` 粒子；`title_control.gd:120/156/162/382–383/411/455` 原画及粒子；`panel_materials.gd:234/236/238/363/373` 图章与卡图。当前 animate_stamp 的两个调用为无文字 TextureRect（CaseWaxSeal、MasteryStamp）；不要把带 Label 的 CoverSeal 混入此例外。

`material_effective_css_scale`：`case_board.gd:1055–1057/1100–1102`、`consultation.gd:877–879`、`paper_drawer.gd:305` 从实际变换计算；`case_flow.gd:437–438`、`commission_panel.gd:311–312` 当前硬写 ONE 与配置字号。`readability.gd:94–119`、`story_notes.gd:192–196` 还有反向字号补偿，迁移时须防止重复补偿。

现用正文为文楷及 Midnight Numeric 复合字体；标题为 ZhiMangXing、LongCang；Noto Sans SC 目前仅列于资源信息。五份 `.ttf.import` 均 MSDF=false、range=8、size=48、generate_mipmaps=false、oversampling=0。

图片导入中 504 份含 mipmap 设置的文件当前均关闭 mipmaps。实际缩放资源包括 `assets/ui/material_v3/red_stamp.png`、封面及标题图层、商品图、RWS 牌面／牌背、场景 C 图及图层。当前 `scene_visual.gd:302` 强制 LINEAR，标题窗光在 130 行强制 NEAREST，未找到 LINEAR_WITH_MIPMAPS。运行时 ImageTexture 重建也须处理 mipmaps：`portrait.gd:86/111/125/298`、`title_control.gd:140/143`、`item_visual.gd:243`；货架与环境的 GradientTexture2D 没有 `.import` 入口。

## 浏览器与性能证据

已通过真实 Chrome 的线上 build-info 确认当前改前页面为 c5dadf3、source_dirty=false、Godot 4.6.3。浏览器使用独立临时 profile；矩阵截图核对 innerWidth/innerHeight/devicePixelRatio、canvas CSS/backing 和 PNG 的真实物理像素，不改写 DPR 属性。

改前 12 张 PNG 已保存 `docs/screenshots/round4/crisp/before/`，共 23,660,794 B；逐张 JSON 保存真实 CSS／DPR、画布与 PNG 物理尺寸、SHA256 及源提交。四组物理尺寸分别为 1536×792、1920×1080、1366×768、1920×1080。前台为首日晨间手账；提问为首案三问开始；推理为同案翻牌后已放入第一条公开证据、展开候选判断。操作通过实际浏览器点击完成，保存流程未绕过。

为 A 的可比较性能测量，使用同一公开导出流程构建隔离的无音乐测量包；只在隔离包加入只读首帧探针。前后相同 Chrome、1024×528 CSS／DPR1.5、独立 profile、同一探针；线上改前截图保留原始发布包。首帧是引擎开始初始化至 Main.ready 后第一个 frame_post_draw，不包含此前的下载和 WASM 编译。各测一次，不作为统计基准。

| 首屏指标 | 改前 | 仅启用正文 MSDF | 变化 |
| --- | ---: | ---: | ---: |
| 首次 Main 绘制 | 8,324 ms | 31,708 ms | +23,384 ms |
| 自有 Chrome 进程树私有内存 | 1,133,690,880 B | 1,213,890,560 B | +80,199,680 B（76.48 MiB） |
| 引擎纹理内存 | 435,336,895 B | 441,934,179 B | +6,597,284 B（6.29 MiB） |
| 引擎视频内存 | 446,003,311 B | 452,600,595 B | +6,597,284 B |

Release Web 静态内存监视器返回 0，不能解释为零内存；RAM 使用进程树私有内存。共享工作集求和仅保留原始 JSON，未当作独占 RAM。前后分别为 9／10 个 Chrome 进程，调度和动态字形生成会影响读数。MSDF 首屏成本明显，不宣称性能改善。读数：`docs/screenshots/round4/crisp/performance-before.json`、`performance-msdf.json`。

## A：正文 MSDF

只改实际使用的霞鹜文楷与 Midnight Numeric 两份 `.ttf.import`：MSDF=true、range=8、size=48、mipmaps=false，字体源文件不变。志莽行书与龙藏体保持原栅格导入，B 将直接设置最终字号，避免变换放大。浏览器已查看标题描边／柔影、印章文字和制作名单正文；正文笔画完整，书法外观保持。截图见 `msdf/title.png`、`msdf/body.png`。

Python 导入设置 1 项通过（启用前两处子断言真实失败）；Godot 实际 FontFile、复合数字基底与中文回退共 11 项通过。隔离网页导入、导出与包冒烟均 exit 0、无引擎错误。默认受限启动一次在引擎输出前崩溃，改用已有可用的本机权限后实际 11/0；崩溃不计通过。

用户最新指示本任务不跑 Standard；本轮使用 Quick 与字体、真实点击、可读性、布局和 GPU 专项验证，不重复旧基线测试。

## B／C：统一界面倍率与内容区密度

`viewport_metrics.gd` 以游戏画布可见 CSS 高度计算并缓存 `ui_scale = clamp(高度 / 720, 1.0, 1.5)`。CSS 尺寸、DPR 与物理画布分别跟踪，两个物理尺寸同为 1920×1080 的全屏场景仍独立排版。`ui_units.gd` 保存原设计尺寸、字号和样式来源，按所属 Window 的 `css_per_local_unit` 换算。实际尺寸采用 `设计 CSS × ui_scale ÷ css_per_local_unit`，字号四舍五入为整数后再应用独立 CSS 下限。`responsive_layout.gd` 把实际 CSS 边界对齐到物理像素，根窗口保持 `gui_snap_controls_to_pixels`。嵌入窗用 CANVAS_ITEMS 绘制 [Godot 4.6 Window 文档](https://docs.godotengine.org/en/4.6/classes/class_window.html#enum-window-contentscalemode)。

- `main.gd`、`status_strip.gd`、`paper_drawer.gd`、`notebook_pages.gd`、`shop_front.gd` 用同一倍率排顶栏、底部导航和两页手账。提示纸先按有效宽度换行，收起后归还原位空间。
- `case_board.gd`、`case_flow.gd`、`case_card_zoom.gd`、`consultation.gd`、`commission_panel.gd` 重排案件及来客区域。步骤、内容和操作区各占一段，短窗在内部滚动。牌面翻转只变换贴图，长牌示随内容增长后随牌面区域滚动。
- 标题沿用 1920×1080 美术参考构图，把位置、字号、描边和阴影直接投影到现有尺寸。书法章的两行文字满足 CSS 字号下限。货架商品数量和浮签使用独立文字层，图片保持投影。工坊和其他窗口沿用主题单位换算。
- 图片 `.import` 及重建的头像、商品回退图、标题灯光、货架阴影和环境粒子生成 mipmaps，装饰用 `LINEAR_WITH_MIPMAPS`。正文两款字体仍关闭字体 atlas mipmaps。

Godot 无头可读性复验覆盖七种视口和 1.5 倍文本，共 15,064 项，零失败。布局核心测试 69 项、活动纹理 28 项、案件布局 80 项、案件流程 320 项、牌面 32 项、委托 67 项及退树 4 项均通过对应专项。自检首轮发现印章和长牌示共 76 处裁切，修正后复验通过。

本地 Web 导出和包冒烟均成功。无音乐测量包使用隔离的只读布局探针，正式渠道保留现有发布流程。PCK 由仅启用字体时的 92,465,496 B 增至 109,781,816 B（+17,316,320 B），含贴图 mipmaps 和本地探针。

## 验证与发布

| Chrome 可见 CSS／DPR | 物理像素 | 倍率 | 前台手账宽度 | 案件主要区高度 |
| --- | --- | ---: | ---: | ---: |
| 1024×528／1.5 | 1536×792 | 1.000 | 93.75% | 54.63% |
| 1280×720／1.5 | 1920×1080 | 1.000 | 75.00% | 66.67% |
| 1366×768／1 | 1366×768 | 1.067 | 74.96% | 67.04% |
| 1920×1080／1 | 1920×1080 | 1.500 | 75.00% | 67.78% |

Chrome 用独立存档实际点击读晨信、接客、三问、翻三张牌，并把首条材料放进第一格。前台、提问、推理四尺寸共 12 张改后原图和尺寸、DPR、取证源码及审计 JSON 位于 `docs/screenshots/round4/crisp/after/`。12 次检查累计观测 461 个可见文字控件及 861 个文字分支节点，缩放误差、低于 14 CSS px 和步骤条遮挡均零失败，Chrome 没有 JS 异常或控制台错误。按同一批原像素放大 200% 的单张对照见 `docs/screenshots/round4/crisp/text-200percent.png`。逐视口读数及 SHA256 见 `layout-verification.json`。

Quick 首轮在第 3 个目标遇到矮窗卡牌落点在滚动窗外，依 fail-fast 退出（2 个目标通过，1 个目标失败，428 项检查）。调整按真实滚动暴露目标的夹具后，两日真实点击专项 796 项断言通过。该次旧进程退树仍有一条引擎错误，修正后退树专项 4 项通过。图形标题 164 项、图形制作名单 184 项及货架 38 项通过。依用户指示使用已有验收推送，Standard 与 Full 未执行。

最终 `shop_ui.gd` 以实际 Windows Compatibility 渲染通过 1,972 项、零失败，产出 30 张图。前台截图为 `.tools/c-ui-captures/front-1280.png`（1280×720）和 `.tools/c-ui-captures/front-1920.png`（1920×1080）。

`f22f935` 与 `3108b4c` 已普通推送至 `codex/round4`。构建与部署均成功。线上 `build-info.json` 确认实际运行 `3108b4c37ccfe3e754731558eae3f858b3796289`，Godot 4.6.3，来源工作树干净。[预览部署](https://github.com/WuTong-ww/MagicStore/actions/runs/46470507860)

在线 Chrome 新建独立存档进入前台，查看窗口模式 1024×528 CSS 与 Chrome 全屏 1280×720 CSS，DPR 均为 1.5。两次画布分别为 1536×792 和 1920×1080 物理像素，顶栏、手账与操作文字均可见。浏览器未记录脚本异常或控制台错误。窗口状态、物理尺寸、截图路径和 SHA256 保存在 `docs/screenshots/round4/crisp/preview-verification.json`。[试玩预览](https://wutong-ww.github.io/MagicStore/preview/)

## 待确认与已知未完成

本任务的实现、取证与发布验收已完成。首屏 MSDF 的耗时和内存增量保留于上表。
