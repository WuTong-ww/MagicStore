# R4-ENDING：店里的灯与后记

## 范围与基线

- 工作区：`D:\MagicStore\.tools\wt-ending`；分支：`codex/r4-ending`。
- 基线：`c5dadf3`（`origin/codex/round4`）。现有工作区的未提交改动不动、不 stash。
- 按任务书的并行说明，仅跑 Quick 和剧情定向测试，Godot 串行；Standard / Full 交合并任务。不推送 round4、不触发预览。
- 不增加存档字段，不改 schema，不改奖励、推理正确答案、终章路线或等待时长。

## 现有结局的计算与显示路径

1. `deduction_board.gd` 结案时按答对格数保存 `case.stars`，最低 1 星；`StoryProgress.on_closed` 把该值记入既有 `story.completions`。
2. `on_closed` 保存终章建议对应的路线，`_sync_candidate` 按事件结果和 `ending.route_by_outcome` 创建重逢里程碑。写信路线按 `delay_by_advice.letter = 4320` 分钟等待三天。
3. `StoryProgress.public_view` 隐藏尚未揭晓的终章，完成后读取固定路线文字和路线标题；此前只有 phone 有标题。
4. `main.gd.open_case_echo` 先经共享动作保存揭晓回执，合上手记后 `_present_revealed_ending` 显示标题和路线文字。`story_notes.gd` 也读取这一公开投影。
5. 五段 `rules.epilogues` 原为固定文字，用于重逢后的来客安排与披露，没有按星数选择版本。

## 实施计划

采用任务书既定设计。新增纯展示投影和独立结局页，以少量挂接复用已有动作、手记和标题流程。

- [x] 数据与投影：`rules.json` 加 tiers、title_rules、四案 regret_text；新 `ending_page.json` 提供文案、字号、亮度和布局，并有校验函数。新增 `EndingSummary` 从五案既有完成记录计算灯数、标题、收尾与后记；新字段缺失时警告并回退旧文案。
- [x] 页面与挂接：独立 `ending_page.gd` 展示标题、路线、收尾、五灯和内部滚动后记；手记揭晓与来客手记显示累计灯数；复用标题的新存档流程和返回标题流程。字号直接设置，不调用文字缩放。
- [x] 验证：覆盖灯数边界、后记、旧数据与视口，保留三条真实路线断言，检查保存失败、重复动作和旧结局读取。串行 Quick 与剧情定向测试的结果见下文。
- [x] 交付：生成 1280×720 三标题 JPG（各 ≤300 KB），并验收 1024×528、1920×1080 与 shop_ui 截图。实际灯数、图形验收和并行差异已记录。

重点检查：未结案按零、动态案件不计入、未揭晓不泄漏结局、写信等待不提前显示、缺少扩展字段仍可读旧档、长段落不横向溢出。

## 验证与交付记录

- 新功能先用独立定向检查验证，再将检查并入已登记的 `tests/story/progress.gd`，避免新增套件路径使 Quick 回退 Standard。
- 灯数投影初始 RED：2 检查 / 1 失败（缺少公开灯数）；对应实现 GREEN：46 / 0。
- 独立页面初始 RED：1 / 1（页面尚不存在）；对应实现 GREEN：24 / 0，覆盖 1024×528、1280×720、1920×1080。
- 独审发现回访文案仍固定为圆满版，增加复现后 RED：84 / 2；修正候选同步与公开披露后，登记剧情目标 GREEN：122 / 0。同步只触及本日 roster 中尚未开始的回访，正常 `_next_day -> plan -> commit` 和旧已规划回访的 `next_customer -> _advance(sync) -> start` 都在保存事务内处理；已开始的对话保留。
- 剧情定向最终运行 128 项全部通过。直接经 `GameState.execute_action_async` 加载仓库已有的 `music_ending_v15.json` 旧档，得到 15 盏和“真正的店主”，加载前后的源文件 SHA256 一致。四盏灯的缺案旧档显示实际灯数并沿用最低档收尾。
- 三条真实路线首次实跑：874 / 1。唯一失败来自新增的 missing_key 零星断言；真实日程在终章之后补完钥匙案，最终保存星数为 1+3+3+3+3=13。已改断言为依实际完成记录验证，不改规则。best 为 15，worst 为 5。
- 三条真实路线最终回归 874 项全部通过。进入 missing_key 终章时的存档没有钥匙案完成记录，结局存档已保存该案 3 星。路线证据见 `.tools/r3-story/playthrough-receipt.json`。
- Quick 停止后串行执行四个剧情定向目标，1,630 项全过。通关 874 项，事务及实际回访 633 项，数据内容 103 项，手记与等待文案界面 20 项。实查五位来客开场分别匹配四段遗憾版和顾念原文，各出现一次。回执为 `.tools/r4-ending/targeted-4dedd72ddd/summary.json`。
- 独立只读审查复核后没有剩余功能缺陷。其范围不替代实际图形验收。
- Quick 第一轮：3 个目标已执行，2 通过 / 1 失败，550 检查；在 `hotfix2_clicks` 的原有“油灯位于手记右下”断言停止。新增总数放在油灯后导致其不再最靠右，已改为总数在前、油灯仍最靠右，待最终 Quick 重跑。
- 额外真实 travel 全对路线：266 / 0，保存 15 盏、high 收尾、标题“灯一直亮着”。用于截图，不用伪造或改写存档。
- 真实图形结局验收：82 / 0，覆盖三种标题的 1024×528、1280×720、1920×1080，实际按钮返回标题、新档写入失败、同 ID 重试与重放、原结局存档 SHA256 不变、第二天揭晓与来客手记累计数。已实际逐张查看三张交付 JPG，另查看 1024 和 1920 布局。
- 工程要求的真机 `shop_ui.gd` 通过 1,454 项，失败 1 项，生成 22 张 PNG。单一失败是 C7 来源审计，独立工作区缺少 `assets/_incoming/g4_v3/` 下 26 张 Git 忽略的本地审计原图。正式运行用大图与小图的 SHA256 全部匹配。双尺寸前台检查图为 `.tools/c-ui-captures/front-1280.png` 和 `.tools/c-ui-captures/front-1920.png`。
- 对照任务书校验全部三段收尾、四段遗憾后记、三种标题规则、路线与等待原文、顾念原文和三张 JPG 的格式与尺寸，全部匹配。
- 修正油灯位置后的 Quick 在旧 `case_board_ui.gd` 首错停止。31 个选中目标中执行 10 个，9 通过、1 失败，合计 1,578 项检查通过、7 项失败。使用未经本任务修改的原始提交 `c5dadf3` 在独立工作区内复现了相同的 7 条失败，包含完全一致的四条 1280×720 越界坐标和三条自由提问断言。清晰度分支已修改这两组测试，合并后按计划复跑。Quick 回执为 `.tools/test-runs/test_5c1ad2d57a8c409aa6fdcb859f35672f/summary.json`，基线日志为 `.tools/r4-ending/case-board-base.log`。Standard / Full 留给合并任务。

| 真实通关路线 | 完成日 | 灯数 | 结局路线 | 收尾档 | 标题 |
| --- | ---: | ---: | --- | --- | --- |
| best | 7 | 15 | phone | high | 真正的店主 |
| worst | 11 | 5 | letter | low | 还没说完的话 |
| missing_key | 7 | 13 | phone | high | 真正的店主 |

### 结局截图

| 标题 | 1280×720 JPG | 字节 |
| --- | --- | ---: |
| 真正的店主 | `docs/screenshots/round4/ending/true-owner.jpg` | 151947 |
| 灯一直亮着 | `docs/screenshots/round4/ending/lamp-stays-lit.jpg` | 151118 |
| 还没说完的话 | `docs/screenshots/round4/ending/unfinished-words.jpg` | 154535 |

三张均为真实 Compatibility 渲染，普通 Git 文件，各低于 300 KB。油灯、标题、案件名、数字、后记均由控件绘制，未新增或重生成美术资源。补充小/大视口和后记检查图在 `.tools/r4-ending/`。

## 待确认

任务书只规定了 1 星与 2 星及以上的后记。缺案的旧档计 0 盏，对应的后记暂按遗憾版显示，便于合并时核对这一边界。任务书的文件边界将功能说明放在 `docs/story/ending_lights.md`。合并时再把该说明同步到 `docs/features.md` 的固定剧情段落。

2026-12-01，用户已明确允许额外同步 `tests/integration/story_transactions.gd` 的这一条旧断言。该测试准备流程默认全部答错，四段预期现在应是 `regret_text`；已在原断言前根据已有 `story.completions[case_id].stars` 选择 expected，再保持“仅出现一次且文案正确”检查。其余事务、失败重试、晚三天、旧档与回访数量断言保留。

## 并行分支说明

以下清单按 `git diff --name-only origin/codex/round4...HEAD` 的顺序排列：

```text
data/story/ending_page.json
data/story/rules.json
docs/codex/review/R4-ENDING.md
docs/screenshots/round4/ending/lamp-stays-lit.jpg
docs/screenshots/round4/ending/true-owner.jpg
docs/screenshots/round4/ending/unfinished-words.jpg
docs/story/ending_lights.md
scripts/story/ending_summary.gd
scripts/story/story_content.gd
scripts/story/story_progress.gd
scripts/ui/case_echo_page.gd
scripts/ui/ending_lamp.gd
scripts/ui/ending_page.gd
scripts/ui/main.gd
tests/integration/story_playthrough.gd
tests/integration/story_transactions.gd
tests/story/progress.gd
```

清晰度分支已修改 `scripts/ui/main.gd` 和 `scripts/ui/case_echo_page.gd`。合并时重点核对 `main.gd` 的结局弹窗、标题返回、来客手记累计行和 `case_echo_page.gd` 的揭晓页页脚。原每案油灯仍固定在最右，累计灯数在其左侧。独立的 `ending_page.gd`、`ending_lamp.gd` 使用直接字号和容器布局，合并任务可在这两个文件接入统一 `ui_scale`。
