# R4-MOBILE 手机横屏紧凑版面与触控

## 基线

- 独立工作区为 `D:/MagicStore-mobile`，起点为 `70b7eb9`。Godot 4.6.3 stable 标准版无头导入成功。
- 项目使用 Compatibility 渲染，stretch 为 `canvas_items / expand`，基准为 1920×1080。原生窗口默认 1280×720，根窗口的 `content_scale_factor` 为 1.0。嵌入窗口继续按各自的局部单位换算。
- Chrome 在 844×390 CSS px、DPR 3 下报告 2532×1170 背板和 2337×1080 逻辑坐标，`ui_scale` 为 1.0。首案提问时客人回复的字号为 18.06 CSS px。
- 从 `70b7eb9` 导出的同口径本地验证包为 `preview-optimized-mobile-comparison`。站点 121,809,673 B，PCK 80,006,488 B，WASM 37,700,666 B。

## 紧凑版面

- 沿用 `ui_scale = clamp(可见 CSS 高度 / 720, 1.0, 1.5)`。可见高度低于 480 CSS px 或宽度低于 760 CSS px 时进入紧凑版。断点在 CSS 尺寸变化时更新。字号继续用每个窗口的局部单位换算，正文 14 CSS px 下限也覆盖次要说明。触控目标按至少 44×44 CSS px 布置。
- 顶栏只保留金币、精力、天数时间和口碑，存档、设置、笔记收进「≡」。底部依次呈现八个入口的图标与短标签，内容宽度不足时打开「店内」抽屉。
- 咨询左栏是裁到胸口的肖像、问题或可横向滚动的牌行。右栏放客人的话和手记，推理分页标签和五步条共用一行，五步条的纸面高度为 32 CSS px，点按区域各留足 44 CSS px。右下主操作固定在内容外。
- 点材料会切到「推理格」，标出可放入的格。候选判断、盖章和结案沿既有保存动作。结案后显示待回音手记，原评分在对应回信到达后揭晓。
- 前台手账、设置、存档和笔记以全屏面板呈现。紧凑标题把两行字放到左上，四个菜单按钮放在右侧，店名可从默认值切换到八个预设。标题阴影随文字一起移动，底图沿用 `assets/ui/cover.webp`。开场手记的关闭键固定在滚动区外。嵌入的全屏窗口使用父视口的逻辑单位，回信内容与关闭键在 Web 高 DPR 下使用实测的 CSS 尺寸。
- 手指滑动超过 10 CSS px 时进入滚动，释放时抑制按钮点击。长按 0.5 秒可查看提示，点其他位置收起。工坊的点选投料、长按加火和研磨动作继续走原控件。普通来客的反馈显示在肖像侧，挑选商品时列表保留独立的触控滚动空间。Godot Web 平台按触摸事件恢复音频上下文，设置显示 iPhone 静音键说明。[Godot Web 输入实现](https://github.com/godotengine/godot/blob/4.6-stable/platform/web/display_server_web.cpp)

## 验收

### Godot 定向测试

| 视口或测试 | 通过 | 失败 |
| --- | ---: | ---: |
| 1276×441 首案 | 123 | 0 |
| 844×390 首案、长按、设置与回信评分 | 155 | 0 |
| 915×412 首案 | 123 | 0 |
| 800×360 首案 | 123 | 0 |
| CSS 断点、单位和窗口缩放 | 81 | 0 |
| 1280×529 矮视窗首案回归 | 220 | 0 |
| `tests/integration/shop_ui.gd` 桌面图形回归 | 1,976 | 0 |

- Quick 在最后两处紧凑反馈与弹窗尺寸修正前运行。4 个目标中通过 3 个，首个失败目标 `drawer_defaults.gd` 的 157 项里失败 6 项，按 Quick 规则停止。独立的 `70b7eb9` 工作树与本分支的定向复跑出现同样 6 项失败，涉及 1024×528、1280×529、1366×625、1280×720 的既有抽屉间距和字号。日志在 `.tools/r4-mobile-drawer-baseline.log`、`.tools/r4-mobile-final-drawer_defaults.log` 和 `.tools/test-runs/test_6e45cdeaf7c74d0182f3c1aa57511a06/summary.json`。
- 桌面图形回归保存 30 张截图。前台截图为 `.tools/c-ui-captures/front-1280.png`（1280×720）和 `.tools/c-ui-captures/front-1920.png`（1920×1080）。
- 844×390 原生测试通过已保存的次日动作准备回信，再点按评分页。浏览器用真实触摸输入接待普通顾客、结算和推进到次日。

### Chrome 设备模拟

| CDP 设备预设 / DPR | 通过检查的点按 | 目标可见最短边（CSS px） | 次日评分 |
| --- | ---: | ---: | --- |
| 844×390 / 3 | 47 | 44.69 | 3 盏 |
| 915×412 / 2.6 | 47 | 48.00 | 3 盏 |
| 800×360 / 2 | 42 | 48.00 | 3 盏 |

- 三个横屏预设均实际触摸新建存档、读信、问三轮、翻三张牌、封三个推理格、结案并推进到次日评分。每次点按前检查目标可见范围及命中，最后用全屏手记的关闭键返回。取证覆盖标题、前台、提问、推理和结果，正文与次要文字达到下限，五步条与内容区分开。
- 从问题按钮开始滑动没有提交提问。首触后三个预设的音频上下文都从 `suspended` 变为 `running`。1024×768 平板与 1280×529 横屏均进入原版面。
- 每个预设横竖屏往返三次，存档版本、三个盖章和结案状态一致，每次运行仅请求一次 PCK。当前网页外壳在竖屏时报告的是放大后的布局视口，例如 390×844 预设折算为 844×1827。800×360 回横屏读值约为 801×361，915×412 首帧为 914×411。实际可见视口与竖屏提示列入外壳待办。
- 本地 CDP 记录为 `.tools/crisp/browser-mobile-acceptance-*/mobile-result.json`。

### 网页导出与内存

同一构建流程的本地预览包包含只读取证探针。导入、导出和 PCK 冒烟均以退出码 0 完成。体积与 Web 内存优化留待外壳分支合并。

| 项目 | 基线 `70b7eb9` | R4-MOBILE |
| --- | ---: | ---: |
| 站点总大小（B） | 121,809,673 | 121,839,164 |
| PCK（B） | 80,006,488 | 80,035,980 |
| WASM（B） | 37,700,666 | 37,700,666 |
| Chrome JS 堆已用（B） | 9,331,392 | 9,191,276 |
| Chrome JS 堆已分配（B） | 11,067,392 | 10,543,104 |
| Godot 纹理内存计数（B） | 594,505,375 | 635,399,799 |

JS 堆与纹理取样均在 844×390、DPR 3 的首案提问页。最终取样中，客人回复为 18.06 CSS px。导出记录位于 `.tools/r3-web/builds/preview-optimized-mobile-acceptance-final/receipt.json`。

### 844×390 截图

五张 JPG 均为 844×390，每张 73,698 至 103,770 B。结果截图拍于次日评分动画结束后。[标题](../../screenshots/round4/mobile/title-844x390.jpg) · [前台](../../screenshots/round4/mobile/front-844x390.jpg) · [提问](../../screenshots/round4/mobile/questions-844x390.jpg) · [推理](../../screenshots/round4/mobile/deduction-844x390.jpg) · [结果](../../screenshots/round4/mobile/result-844x390.jpg)

## 文件清单

| 文件 | 改动 |
| --- | --- |
| `data/ui/responsive.json` | 断点、布局尺寸、触控参数和简体中文文案 |
| `scripts/ui/responsive_config.gd`、`viewport_metrics.gd`、`ui_units.gd`、`responsive_layout.gd` | 参数校验、CSS 尺寸换算和全屏窗口 |
| `scripts/ui/main.gd`、`status_strip.gd`、`paper_drawer.gd`、`notebook_pages.gd`、`readability.gd` | 顶栏、导航、菜单、手账与窗口 |
| `scripts/ui/title_control.gd`、`cover_typography.gd` | 横屏标题、固定关闭键和店名轮换 |
| `scripts/ui/case_board.gd`、`case_flow.gd`、`compact_case_flow.gd`、`case_deduction_slot.gd`、`consultation.gd`、`commission_panel.gd` | 两栏首案、证据标签、高亮、固定主操作与次日评分所需的普通委托流程 |
| `scripts/ui/mobile_touch.gd`、`scripts/shop/craft_control.gd`、`craft_surface.gd` | 触摸滚动、长按提示及工坊手势 |
| `tests/suites/r4_ui.txt`、`tests/ui/crisp_units_core.gd`、`mobile_case_taps.gd` | 断点与四尺寸首案验收 |
| `docs/features.md`、`docs/screenshots/round4/mobile/` | 功能记录与五张横屏验收截图 |

## 并行分支说明

- 改动集中于 `data/ui/responsive.json`、`scripts/ui` 中的视口换算、标题、外框、窗口、手账与案件容器、工坊的触摸手势标记，以及 `tests/ui`、`tests/suites/r4_ui.txt`、功能文档和截图。引擎、存档 schema、剧情和牌数据沿用现有版本。
- `r4-polish` 合并时核对 `case_board.gd` 的手记容器与 `case_flow.gd` 的牌行宽度传参。单张牌尺寸公式、牌示纸条和 `card_faces.gd` 继续由牌面分支维护。
- `r4-ending` 合并时核对 `main.gd` 的窗口适配和 `case_flow.gd` 的结果容器。专用结局窗口沿原有布局，紧凑适配留待合并。
- `r4-websize` 合并时用外壳最终报告的 CSS 可见区域验证一次 `ViewportMetrics`。确认旋转时的 CSS 尺寸、DPR 和 Godot 背板仍同步。
- 外壳待办包括竖屏与加载阶段提示、viewport meta、`touch-action`、`overscroll-behavior`、`100dvh` 与 `visualViewport` resize、安全区、Android 全屏按钮、iPhone 主屏幕安装入口和 manifest。
- 下载大小提示、PCK 减重与过滤、纹理尺寸和驻留优化、IndexedDB 不可用时的提示、`-Standard` 与 `-Full` 留待合并。当前 Pages 工作流由 `codex/round4` 触发。
- 真机待确认包括 iOS Safari 的内存上限、硬件静音键、虚拟键盘和长按表现。
