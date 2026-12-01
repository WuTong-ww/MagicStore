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

## 字体子集化

正文和 Noto 资源各保留 8,262 个字符，包括规范字表 8,105 字、95 个可打印 ASCII、中文标点、游戏文案，以及仓库已有字覆盖检查使用的测试和封面源文案用字。正文中文只需要 Midnight Body。原生资源和工具仍引用 Noto，保留同覆盖范围的 Midnight Sans。优化网页版沿用排除 Noto 的配置。

书法文字按实际渲染角色取字。Midnight Brush 用于游戏标题和制作名单标题，Midnight Subtitle 用于副标题，Midnight Loading 由网页构建从文字里提取。三套都含可打印 ASCII。制作名单正文继续用文楷，数字继续用 Midnight Numeric。OFL 原版权与许可、源与派生 SHA256 见 [第三方资料](../../third-party.md)。

| 资源 | 子集字符数 | 原版字节数 | 子集字节数 |
| --- | ---: | ---: | ---: |
| Midnight Body | 8,262 | 25,928,940 | 4,226,044 |
| Midnight Sans | 8,262 | 17,772,300 | 4,566,672 |
| Midnight Brush | 118 | 4,063,532 | 32,236 |
| Midnight Subtitle | 110 | 5,162,508 | 25,968 |
| 四套 TTF 合计 |  | 52,927,280 | 8,850,920 |

四套 TTF 共减少 83.3%。Midnight Loading 构建产物从 81 字符、19,272 B 增至 169 字符、28,272 B。原版封面字体保留固定哈希，核验运行子集中每个已编码字形与原版的轮廓和字宽。字体 `.import` 文件沿用清晰度提交的设置。

复现命令使用 fontTools 4.25.0。

~~~powershell
python -B tools/fonts/subset_runtime.py --extract-tgh .tools/unihan-17.0.0.zip
python -B tools/fonts/subset_runtime.py --build --specimens .tools/font-specimens
~~~

工具从 Git `f22f935` 读取原字体，分别运行等价于下列 `pyftsubset` 命令，再改写派生字体的内部名称。第一条命令用于从已下载的官方数据重新生成已入库字表。

~~~text
python -m fontTools.subset SOURCE --unicodes-file=unicodes.txt --output-file=subset.ttf --no-ignore-missing-unicodes --layout-features=* --name-IDs=* --name-languages=* --name-legacy
~~~

样张位于本工作区的 `.tools/font-specimens/`。对正文、Noto、标题书法、副标题和实际生成的 Midnight Loading 进行了渲染，字符映射检查拒绝缺字和零号字形。

字体专项 Python 18／0，Godot MSDF 11／0，仓库原有 CJK 覆盖 2,027 字无缺失。再次生成四套 TTF，逐字节与提交文件一致。

## 并行分支说明

- 牌面文件包括 `data/ui/case_board.json`、`scripts/ui/case_board.gd`、`scripts/ui/case_board_config.gd`、`scripts/ui/case_flow.gd`、`tests/ui/card_faces.gd`、`tests/ui/short_case_clicks.gd`、`tests/suites/map.json` 和两张牌面 JPG。
- 字体文件包括 `assets/fonts/` 下的文楷、Noto、志莽行书、龙藏体四个 TTF，`tools/fonts/` 下的构建脚本、规范字表与 Unicode 许可，`tests/art/test_runtime_font_subsets.py`、`tests/art/test_cover_integration.py`、`tests/web/font_artifact.py`，以及经确认允许的 `tools/art/cover_provenance.py`、`tools/web_build.py`。说明见 `docs/features.md`、`docs/third-party.md` 和本文件。
- 网页瘦身已改 `tools/web_build.py`、`docs/features.md`、`docs/third-party.md`。合并时核对加载字体 ASCII、子集来源和导出许可列表。贴图和字体 `.import`、导出预设、`web/` 及工作流均沿用基线。
- 结局若修改案件页，合并时核对共用的 `scripts/ui/case_flow.gd`、`data/ui/case_board.json` 和功能文档。本分支的案件脚本改动集中在牌桌布局。
