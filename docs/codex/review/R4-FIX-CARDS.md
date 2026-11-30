# 第四轮牌面修复与字体子集

日期 2026-12-01。分支 `codex/r4-polish`。起点 `3108b4c`，已包含界面倍率和 MSDF 提交。

## 牌面

旧的隐藏牌示断言已过时，牌面至少 150 CSS 像素的规则继续有效。原来按牌宽 1.6 倍给纸条留位，五张牌在短窗口会争用同一横向空间。

- `scripts/ui/case_board.gd`、`scripts/ui/case_board_config.gd`、`data/ui/case_board.json` 管理等宽牌示、短窗下限、牌间距和纸条尺寸。
- 经确认允许的 `scripts/ui/case_flow.gd` 接入牌桌尺寸计算，并由现有滚动区承接空间不足的情况。正常牌面仍为 7∶12。
- 牌示先按字宽横排，再把第三行之后的内容替换成省略号。完整显示预览文字，用 `MOUSE_FILTER_IGNORE` 把指针交给卡牌。长牌示仍可在放大卡片中读取。窄到六字无法排入一行时显示牌名，全文继续由放大卡片提供。
- `tests/ui/card_faces.gd` 和经确认允许的 `tests/ui/short_case_clicks.gd` 验证五张牌的命中、保存后牌示、放大和尺寸。`tests/suites/map.json` 为 `case_board*.gd` 和 `case_card*.gd` 显式选择两项用例。
- `docs/features.md` 记录玩法与验证入口。

## 回归与截图

| 验收目标 | 通过 | 失败 |
| --- | ---: | ---: |
| 牌面定向 `card_faces.gd` | 268 | 0 |
| 真实首案 `short_case_clicks.gd` | 220 | 0 |
| 两张首案图形验收合计 | 248 | 0 |
| `note_tabs.gd` | 37 | 0 |
| `note_read_receipts.gd` | 12 | 0 |
| `no_clipped_text.gd` 最终复测 | 15,050 | 0 |
| `front_guest_summary.gd` | 28 | 0 |
| `web_performance.gd` | 54 | 1 |
| `tests/runner` | 27 | 0 |
| 商店 `shop_ui.gd` 图形 | 1,457 | 1 |

Quick 使用 `run.ps1 -Quick -Jobs 1`，选中 112 个目标，3 通过、1 失败、108 因首错停止未执行。其中 `hotfix2_clicks.gd` 的两日真实点击 766／0，首案回音 84／0，小委托 67／0。抽屉默认行为用例 151／6，六项失败均在 3108b4c 基线逐项复现。回执 `.tools/test-runs/test_605e4fa438344069899b134a3100f6bc/summary.json`。

清晰度基线 `3108b4c` 复现网页性能原有的一项失败，隐藏旧对话时仍准备了 CPU 头像。商店 C7 仅因缺 26 张 `assets/_incoming/g4_v3` 本地取证源图失败，基线同样缺少这些源图。商店图形共生成 22 张实际帧，含 `.tools/c-ui-captures/front-1280.png`（1280×720）和 `front-1920.png`（1920×1080）。

Standard／Full 留给合并。并行分支的 Quick 和定向测试逐个启动 Godot。

制作名单末轮回执的历史目录未出现在当前工作区。用 `c5dadf3` 的改动路径、套件和选测映射重建 48 个目标的顺序，确认 `card_faces.gd` 排第 42，后续依次是 `note_tabs.gd`、`note_read_receipts.gd`、`no_clipped_text.gd`、`front_guest_summary.gd`、`web_performance.gd` 和 `tests/runner`。

- [1280×529 首案五选三](../../screenshots/round4/cards-fix/cards-1280x529.jpg)
- [1024×528 首案五选三](../../screenshots/round4/cards-fix/cards-1024x528.jpg)

## 并行分支说明

本分支修改牌桌脚本、配置、牌面测试与选测映射，新增两张首案截图。网页瘦身与结局分支合并时需核对同一文件的修改。
