# 结局：店里的灯

灯数由五案既有 `story.completions[case_id].stars` 求和。未完成的固定案为零，普通生成案件不计入。正常范围为 5–15。旧档仍走现有读取流程，展示从已保存的星数派生，存档格式沿用现有版本。

`data/story/rules.json` 的 `ending.tiers` 从高到低选择收尾。13–15 为 high，9–12 为 mid，5–8 为 low。缺案旧档若低于 5 盏，则沿用最低档收尾并显示实际灯数。`title_rules` 按顺序匹配。phone 且至少 13 盏为“真正的店主”，其余至少 9 盏为“灯一直亮着”，8 盏及以下为“还没说完的话”。路线旧标题用于缺字段时回退。终章路线正文与写信等待三天沿用原规则。

四段案件后记按对应案件星数选择。至少 2 星显示原文，低于 2 星显示任务书提供的遗憾文案。顾念始终沿用原文。结局页按林照晚、皮特·莫里斯、沈念秋、玛丽安·劳伦、顾念排序。尚未开始的回访在保存前选择同一版本，已经发生的对话保留。

独立结局页依次显示标题、路线正文、灯数收尾、五盏油灯及案件名、总分、内部滚动后记和“再开一家店”“回到标题”。一、二、三星亮度由 `data/story/ending_page.json` 配置，数字与文字均为动态控件。页面字号直接设置，不用 `node.scale` 缩放文字。新店按钮打开既有标题命名表单，创建、写入失败、重试和同 ID 重放继续使用原 `GameState.execute_action_async` 路径。

第二天手记揭晓页与来客手记顶部显示“店里的灯：x 盏”。公开投影不包含门槛配置；写信等待期间只有既有 waiting_text，未保存揭晓回执时不公开完整结局。

缺少 tiers、title_rules、case_id 或 regret_text 时，校验保留兼容性、集中记录一条警告，并对缺失的部分回退原路线或后记文案。新页面 JSON 有独立校验函数。

`tests/story/progress.gd` 已登记在现有测试套件，扩展覆盖灯数六个边界、标题路线、四案两种后记、缺案、旧配置、回访一致性、真实 schema 15 结局存档和三个视口。`tests/integration/story_playthrough.gd` 保留三条原流程与原断言，新增灯数、标题、后记和旧结局读取验证。

首次三路线实测为 best 15、worst 5、missing_key 13。missing_key 入终章时确实缺钥匙案，但继续实际日程后在最终展示前补完该案，所以最终为 13，而非按进入终章时估计的 10。缺案按零仍由单元测试覆盖，未更改规则来迎合断言。

截图复现（按顺序、单个 Godot 进程）：

1. `--headless --path . --script res://tests/integration/story_playthrough.gd` 生成三条真实路线的存档。
2. `--headless --path . --script res://tests/integration/story_playthrough.gd -- --ending-travel` 生成全对 travel 路线存档。
3. `--path . --script res://tests/integration/story_playthrough.gd -- --ending-ui` 从原样复制的存档加载真实结局，检查三视口，生成三张 1280×720 JPG（每张 ≤300 KB），另核对标题、新档失败、同 ID 重试与重放、次晨累计灯数和手记累计灯数。

按并行任务的文件边界，本说明供合并任务更新 `docs/features.md` 的“固定剧情”段落；本分支不改该共享文件。
