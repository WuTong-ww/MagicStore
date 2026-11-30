# R4-HOTFIX — 矮视窗可玩性修复

## 任务与边界

- 日期：2026-11-30。
- 分支：`codex/round4`。
- 目标：在 1280×529 浏览器视口只靠可见控件点击完成第一案，兼顾 1366×625 与原四种视口。
- 不改 main、不强制推送、不删除分支、不重新生成美术、不改剧情文字或存档 schema。

## 第 0 步

- `git status --short --branch`：工作区干净，当前为 `codex/round4`，无需 stash。
- `git fetch origin`：成功。
- `git checkout codex/round4`：成功，已在目标分支。
- `git pull --ff-only`：成功，Already up to date。

## 修改与根因

已定位：`case_board.gd` 的矮视窗手记从 y=0 铺开，`case_flow.gd` 的步骤条独立置于更高层；问题区沿用固定设计坐标；牌下 `CardClueStrip` 接收鼠标。保存期间 `_set_busy` 禁用控件，后续点击没有反馈。

| 范围 | 文件与修改 |
| --- | --- |
| 案件布局与输入 | `scripts/ui/case_flow.gd`、`case_board.gd`、`consultation.gd`：同一 VBox 划分步骤、内容、操作栏；肖像独立侧栏；问题内部滚动、手记左右独立滚动；三问结束后的问答记录独占页面；装饰不截获点击，删除牌下窄线索条。 |
| 主按钮与盖章 | `case_flow.gd`、`case_board.gd`、`data/ui/case_board.json`、`panel_materials.json`：灰色禁用、原因纸条、达标轻弹；40px 红章，选中纸条预留章位，保存成功后播放 stamp。 |
| 操作反馈 | `scripts/ui/main.gd`、`data/ui/shell.json`、`shell_config.gd`：点击附近的 18px 纸条，显示 2.5 秒再淡出；保存中点击保持按下反馈，不排队、不额外执行动作。 |
| 顶栏与笔记 | `paper_drawer.gd`、`responsive_layout.gd`、`main.gd`、`story_notes.gd`：顶栏 16px 左内边距且保持最上层；手账与窗口避开顶栏；矮视窗不再缩小整本正文，笔记正文／结语字号一致。 |
| 文字与校验 | `readability.gd`、`case_board_config.gd`、`shell_config.gd`：中文智能换行、按钮随正文增高，左右至少 14px；新增配置字段校验。 |
| 加载页 | `web/shell.html`、`data/build/cover.json`、`tools/web_cover.py`：文字和进度条共用 78% 深色纸带，参数沿用 data 配置并校验。未更换底图。 |
| 回归 | `tests/ui/short_case_clicks.gd`、`case_flow_clarity.gd`、`card_faces.gd`、`tests/suites/r4_ui.txt`、`data/ui/readability.json`：真实鼠标首案、五张牌三位置命中、保存失败与忙碌反馈、材料提示、六视口。 |
| 既有布局契约与笔记 | `tests/integration/polish_layout.gd`、`polish_ui.gd`、`polish_material_ui.gd`：用内容区边界替代旧的整屏覆盖断言，先进入提问再检查问题；`tests/ui/no_clipped_text.gd` 增加笔记避开资源顶栏、正文 CSS 字号检查。 |
| 自由提问与测试夹具 | `tests/integration/story_board_ui.gd`：新增自由输入与问题／推理页互不覆盖断言；`style_report_ui.gd`：Main 就绪后先初始化无头窗口尺寸，再打开首个弹窗。 |
| 文档与截图 | `docs/features.md`、本记录、`docs/screenshots/round4/hotfix/` 四张 JPG。 |

未修改剧情 JSON、GameState 动作结算、SaveService 或存档 schema；未新增外部素材，原图和音效均复用。

## 实施计划

本次由当前工程师连续实施，按用户要求自检一次、修正后确认，不增加独立代理审查轮次。

- [x] 在 `tests/ui/short_case_clicks.gd` 加入真实坐标首案测试：每次点击先确认可见、裁剪区域与 `gui_get_hovered_control()` 命中；覆盖五张牌上/中/下部、保存中反馈、纸条反馈、步骤条和脸部避让。
- [x] 在 `case_flow.gd` 使用同一 VBox 安排步骤条、内容区、底部操作区；`case_board.gd` 将手记、牌、提问纳入内容区，左右页独立滚动；`consultation.gd` 将肖像约束在独立侧栏。
- [x] 删除牌下线索，牌名保留一行；主按钮未达条件使用灰色纸面并显示原因，满足时回红轻弹；纸条按钮保持中文换行与至少 12px 左右内边距；保存成功后显示约 40px 印章并播放 stamp。
- [x] 在 `main.gd` 用靠近操作位置的 18px 纸条替代左下浮字，2.5 秒后淡出，保存期间点击禁用控件也提供按下反馈；`paper_drawer.gd` 从顶栏下方开始；顶栏增加 16px 左边距，笔记保持正文字号；加载页增加深色半透明纸带。
- [x] 保留现有视口，加入 1366×625（1280×529 已在当前 JSON 中）及原宽屏覆盖；定向自检、修正后运行一次 `run.ps1 -Test`，执行图形 shop_ui，保存四张 ≤300KB 热修复 JPG。
- [x] 更新 features 与本记录，提交 `[R4-HOTFIX] 矮视窗可玩性修复`、推送目标分支、等预览更新，再在浏览器 1280×529 实际完成首案并补验收记录。

## 验证

- 原始版本坐标测试：62 项检查，18 失败。错误覆盖步骤条压住回复、脸部位置及多张牌点击落到透明容器。
- 定向自检：坐标首案 169／0，流程清晰度 110／0，牌面 15／0。新增真实保存失败不更新显示、延迟保存期间二次点击提示且不结算第二张、错误材料不改存档、提示按时淡出。
- 图形坐标首案：183／0，实际完成首案并显示 3 星。截图来自 Godot 4.6.3 Compatibility 实机渲染，非拼图。
- 自检修正：主按钮原因增加纸条底色，红章为答案文字预留边距，前台手账移除强制 480px 内容最小高度；笔记弹窗保留同步变换初始化，居中显示后再恢复顶栏预留区域。
- 六种可读性／流程尺寸：1280×529、1366×625、1280×720、1366×768、1920×1080、2560×1440。当前基线已含 1280×529；保留全部原尺寸并扩展为六种。
- 首轮完整自检在定位两组失败后停止：旧 `polish_layout` 强制整屏手账／未进入提问就要求显示问题，以及自由提问缩窗后沿用旧尺寸（158／11）；为所有工具弹窗预留顶栏导致三个旧工具最小高度不足（146／3）。旧断言已改为预留区域，顶栏预留收窄到笔记窗口，自由输入随内容区实际尺寸重排。未删测试或跳过目标。
- 首轮文字自检 13128 项断言无失败，但有两条笔记页签零变换引擎错误，因此不计为全绿。恢复同步初始化后，独立笔记诊断无引擎错误，正文实际 18.007px。窗口确认 146／0，缩窗布局确认 159／0。
- 最新图形首案 183／0；规定的商店图形回归 1689／0，生成 30 张 PNG（含 1280×720、1920×1080）。
- 沙箱运行在已完成 32 个目标无失败后，环境预检发现连 127.0.0.1 都被拒绝（WinError 10013）；停止该次运行，日志保留为 `.tools/hotfix-confirm-full-suite.log`。正常进程权限的回环连接预检通过后，使用相同命令进行全量自检，日志 `.tools/hotfix-confirm-native-full-suite.log`。没有删测试、跳过目标或修改测试网络规则。修正后的最终全量确认单独记录。
- 完整自检进一步检出 `story_board_ui.gd` 两条真实回归：预保存的自由提问在第五案前置剧情结束后，输入框覆盖问题区。修正为右栏保持 CSS 字号、手记／说明页在左栏独立显示，并新增与其他纸面不相交的断言。此项不归为旧断言；最终确认结果待记录。
- `style_report_ui.gd` 843 项断言通过，但首个弹窗报告位置越界。诊断确认无头窗口初始为 100×100，关闭根拉伸后变为 64×64，测试直到首个弹窗后才设置尺寸；新顶栏预留起点为 112px，暴露了夹具初始化缺失。现于 Main 就绪后先设置 1280×720，再打开首个弹窗，保留全部断言；定向确认 843／0 且无引擎错误，日志 `.tools/hotfix-style-report-confirmed.log`。
- 800×600 旧外壳检查检出紧凑图标缺少主题间距（1774／24），以及顶栏缩放后按钮字号未重算（115／3）。修正图标宽度、保留已计算的 CSS 点击高度，并仅在顶栏实际缩放变化后排入可读性重算；定向确认分别为 1774／0、115／0。
- 完整自检收尾：227 个目标执行，4 个失败目标即上述剧情板、风格夹具与两组紧凑顶栏检查；所有修正已完成。其余目标含六视口长文案 13150／0、无头真实点击首案 175／0、网页性能 55／0。最终确认命令保持 `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/dev/run.ps1 -Test`，日志 `.tools/hotfix-final-full-suite.log`；该次运行期间不再修改代码。
- 最终完整确认：**227 个目标通过，0 个失败，退出码 0**。其中剧情板 175／0、风格窗口 843／0、紧凑外壳 1774／0、外壳边界 115／0；六视口流程 110／0、真实点击首案 175／0、长文案 13150／0、网页性能 55／0。没有跳过目标或压低断言标准；滚动页内的离屏条目按可滚动内容验证，真实点击测试另行滚动并命中目标。

### 1280×529 截图

| 画面 | 路径 | 字节 |
| --- | --- | ---: |
| 提问 | `docs/screenshots/round4/hotfix/questions-1280x529.jpg` | 94965 |
| 翻牌 | `docs/screenshots/round4/hotfix/cards-1280x529.jpg` | 114131 |
| 推理 | `docs/screenshots/round4/hotfix/deduction-1280x529.jpg` | 104654 |
| 结果（3 星） | `docs/screenshots/round4/hotfix/result-1280x529.jpg` | 95057 |

### 规定的商店图形回归

- 1280×720：`.tools/c-ui-captures/front-1280.png`、`.tools/c-ui-captures/consultation-1280.png`。
- 1920×1080：`.tools/c-ui-captures/front-1920.png`、`.tools/c-ui-captures/consultation-1920.png`。
- 其余经营场景、档案与设置共 30 张实际 PNG，保留在同一目录。`shop_ui.gd` 图形运行结果 1689／0。

## 发布

- 代码提交：`06019bc920368728d5f46a427dada977c1757423`，提交信息 `[R4-HOTFIX] 矮视窗可玩性修复`，33 个文件。
- 已正常推送到 `origin/codex/round4`；未改 main、未强推、未删除分支。提交后工作区干净。
- 预览工作流：[46362425926](https://github.com/WuTong-ww/MagicStore/actions/runs/46362425926)。实际线上 [build-info.json](https://wutong-ww.github.io/MagicStore/preview/build-info.json) 已更新为上述代码提交；`source_dirty=false`、Godot `4.6.3.stable.official.7d41c59c4`、`variant=preview`、`music_included=true`。

### 线上真实浏览器验收（2026-11-30）

- 地址：[第四轮预览](https://wutong-ww.github.io/MagicStore/preview/?hotfix=06019bc)。发布后核对版本，再开始实玩。
- 环境：Chrome 控制连接不可用，系统窗口读取超时，因此本次线上实玩使用内置浏览器。视口覆写为 1280×529，DOM 实测文档与画布均为 1280×529；未将自动测试代作浏览器实玩。结束后恢复临时视口设置。
- 新建独立店铺「矮视窗验收1130」，读晨间来信，从「请下一位」开始，依次点击听来意、三轮提问、翻牌、三格推理与盖章、选择建议、确认结案、查看结果。
- 按第 3、5、4 张牌的上部实际点击，三张均正常翻开；牌名横排。条件未满足时主按钮灰色并显示缺项，三张牌／三枚章齐备后转红。
- 第一条「邀请函背面」与第一个推理格实际点中，步骤条没有压住手记。左右页实际独立滚动，分别放入邀请函背面、夹在书里的回信与更新告示，三格均保存盖章。
- 顾客脸部、问题按钮、顶栏金币与时间完整可见；材料提示显示在点击位置附近。加载文字／进度条有深色纸带且不遮标题。打开「前任店主的笔记」复核，窗口从顶栏下方开始，正文可读。
- 最终可见结果为「这一席话 · 3 星」，三格均有正确勾选。浏览器控制台 error 日志为空，结果页保留在浏览器中。
- 本次结果记录与 features 更新使用文档提交补交，不修改已全绿的游戏代码，也不触发第二次预览构建。

## 待确认

暂无。

## 已知未完成

无任务范围内未完成项。Google Chrome 的独立实玩未进行，原因及实际替代验收环境已在上方说明。
