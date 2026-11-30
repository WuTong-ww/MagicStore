# 标题制作名单

日期：2026-11-30；分支：`codex/round4`；起点：`669c2e5`。

## 实施计划

- [x] `data/ui/title.json`：有序分段内容和专用排版参数；保留旧正文回退。校验拒绝畸形段落、空文案及不安全资源路径。
- [x] `title_credits.gd` 与标题入口：沿用现有纸面，标题志莽行书、正文文楷、团队姓名大一号居中；仅内容滚动，返回固定，支持滚轮、拖动与上下键／Esc。
- [x] 三尺寸定向验收、旧配置回退与无写盘检查；运行 Quick 并保留首错停止回执，1280×720 JPG 与 AGENTS 要求的 shop_ui 图形检查完成；按用户后续明确指令不跑 Standard／Full。功能文档已更新，变更随指定提交普通推送。

## 素材核对

依据 `docs/third-party.md`、`assets/fonts/*OFL*`、`assets/audio/KENNEY-LICENSE.txt` 与 `assets/audio/ui/r4/LICENSE-*.md`。

- Godot：MIT；引擎内附第三方声明继续保留在原许可证文件。
- 运行字体：霞鹜文楷、其派生 Midnight Numeric、志莽行书、龙藏体；均 SIL OFL 1.1。Noto Sans SC 随原生资源分发，但优化网页包明确排除；该行仅在实际字体资源存在时显示。网页加载文楷子集属于同一字体派生，不冒充另一外部字体。
- Kenney：实际采用 Interface Sounds、UI Audio、RPG Audio 三包，作者 Kenney Vleugels，CC0 1.0。
- Cozy Tunes：作者 pizzadoggy，沿现有定制 License Agreement 登记，不写成 CC0；仅在实际带音乐的包中显示。四首网页曲目及来源已由现有构建清单登记，本任务不新增或读取音频内容。
- Rider–Waite 1909：Pamela Colman Smith 绘，沿已有原作公有领域登记。
- 不列仅供本地制作的 FFmpeg、imageio、cryptography、fontTools，以及未用于正式标题的马善政候选字体。自生成美术按用户指定归入协作工具，不杜撰第三方许可。

## 验收与发布

- 先运行新增定向用例，旧实现按预期失败：缺少结构化段落。实现后实际验证旧配置回退、团队顺序和真实输入路径。
- 初次严格边界检查发现 1024×528 下末尾纸条约 0.00005px 的浮点溢出。为内容末尾加入既有段落间距的纸面留白，保持矩形断言，不放宽测试。
- 实际 Compatibility GPU：1024×528、1280×720、1920×1080，179 项检查、0 失败、退出 0。确认滚轮、拖动、上下键、到底、返回、Esc 与重开回顶；截图为 1280×720 实际帧缓冲，已看图核对字体、姓名顺序和固定返回。
- 最终定向无头确认：182 项检查、0 失败、退出 0；增加缺失资源不列入署名、旧正文在纸面滚动区实际可见、旧配置返回按钮可见等边界。
- 请求的 JPG：`docs/screenshots/round4/credits.jpg`，quality 85。标题其他按钮与游戏流程、剧情、存档 schema 均未改动。
- AGENTS 指定 shop_ui：1743 项检查、0 失败，实际 Compatibility 图形截图 30 张，退出 0。包含 1280×720 和 1920×1080 的实际尺寸检查。
- Quick 首错停止于旧 `polish_wheel.gd`：它在手账仍收起时计算长内容并测试滚轮，违反现有默认收起行为。仅修测试准备，明确展开独立夹具并新增可见断言；原滚轮、溢出与存档字节断言全部保留，没有修改手账界面。
- 原始 Quick 回执完整保留：`test_d7cc394cc40e4c21ae69d2f9c7337c9f`，12 个目标已通过、1 个失败。继续执行同一选测集合的失败项与未完成项，沿用同一调度器、存档隔离和首错停止；不重复已通过的两日流程。续跑回执显式记录原回执及复用目标，最后按唯一目标汇总。完成后补记最终集合结果。Standard／Full 按用户明确后续指令不执行。
- 第一次续跑的滚轮用例已通过；随后旧材质用例仍要求推理候选旋转，与已上线的防越中缝水平纸条冲突。保留独立松散纸条的实际旋转变化检查，新增推理候选严格水平断言；原保存失败、稳定重建及角度上限检查全部保留。仅同步旧用例，不修改任何其他界面；原始失败续跑回执也保留。
- 第二次续跑：`credits_quick_continue_380ec1c950e440f492106c7824908ca5`。48 个选中目标中，41 个唯一目标已通过；旧 `tests/ui/card_faces.gd` 的一个目标失败（2 项断言），后续 6 个目标因首错停止未执行。失败断言仍要求 1280 宽牌面至少 150 CSS px，以及隐藏牌下牌示；现有布局为容纳 1.6 倍宽横排牌示会适配牌面宽度，且已按上一轮要求恢复牌示。该测试未更改，失败原样保留；本轮制作名单和标题创建、载入、异常配置等相关用例已通过，未扩展到其他产品界面。**Quick 未全绿，不声明完整回归通过。**
- 独立只读代码审查及两处旧用例的追加审查均未发现已确认问题；产品界面限于标题制作名单，原保存与材质断言保留。

## 文件清单

- `data/ui/title.json`：段落、团队及授权内容，独立字号与间距配置。
- `scripts/ui/title_config.gd`：严格段落／资源路径校验及旧字段兼容。
- `scripts/ui/title_credits.gd`：制作名单专用纸面和输入处理。
- `scripts/ui/title_control.gd`：接入专用面板，沿用其他标题按钮与布局。
- `tests/integration/title_credits.gd`、`tests/suites/r4_cover.txt`：配置回退、顺序、资源存在性、三视口与真实输入回归，加入相关选测。
- `tests/integration/polish_wheel.gd`：仅更正独立手账滚轮夹具的展开前提，不改其他界面。
- `tests/integration/polish_case_materials.gd`：分别验证松散纸条变化与已上线的页内水平约束，不改其他界面。
- `docs/features.md`、本审阅包及 `docs/screenshots/round4/credits.jpg`：功能说明、验收与请求截图。

## 截图

- `docs/screenshots/round4/credits.jpg`：1280×720，144,712 B，普通 Git 文件，无 LFS 过滤。
- `.tools/c-ui-captures/front-1280.png`：AGENTS 指定的 1280×720 商店画面。
- `.tools/c-ui-captures/front-1920.png`：AGENTS 指定的 1920×1080 商店画面。

## 待确认

本任务无新增许可不明素材。Cozy Tunes 历史原包版本核对状态沿用现有资源文档，不改变既有分发授权结论。

## 已知未完成

Quick 中旧卡牌断言的更新及首错停止后的 6 个非标题目标留待对应界面任务处理；Standard／Full 按用户指令不执行。本次制作名单的功能、配置回退、三尺寸图形及请求 JPG 已完成。
