# R4 网页按钮结果首帧

基线为 `codex/r4-saveperf` 的 `e191631`。使用 Godot 4.6.3 本地 Preview 导出与本机 Chrome 158，窗口为 1920×1080。自动化通过实际鼠标操作进入首案，使用本地离线内容。

定位导出在首帧探针上临时记录 43 个脚本内的函数进入和退出。表中按每个动作样本的平均自耗时排序，扣除被观测的子函数，包含从该函数调用的引擎或未单独加探针代码。粒度下限为 65 微秒。定位探针产生额外负载，交互结果使用无函数探针的独立导出测量。

## 改前热点

### 提问（3 次）

| 函数 | 文件 | 自耗时 ms | 调用次数 | 工作 |
| --- | --- | ---: | ---: | --- |
| `_apply_font` | `scripts/ui/ui_units.gd` | 397.1 | 382.0 | 投影字号、检查主题和写入控件字号 |
| `_apply_style_overrides` | `scripts/ui/ui_units.gd` | 347.1 | 965.0 | 遍历覆盖项并将样式拷贝到当前视口单位 |
| `build` | `scripts/divination/emergent_case_catalog.gd` | 152.8 | 1.0 | 重新读取运行规则、加载固定案件并构建本次存档的案件目录 |
| `valid` | `scripts/ui/viewport_metrics.gd` | 138.1 | 1363.3 | 检查视口单位和 CSS 测量字段 |
| `_ensure_node` | `scripts/ui/ui_units.gd` | 111.4 | 976.3 | 递归扫描控件树并分发每个节点的单位处理 |
| `refresh` | `scripts/ui/case_flow.gd` | 98.1 | 2.0 | 刷新推理流程导航、动作按钮、内容页和布局 |
| `_reflow_notice` | `scripts/ui/main.gd` | 49.1 | 3.0 | 重新拟合外层反馈纸条的尺寸和位置 |
| `font_floor` | `scripts/ui/ui_units.gd` | 48.1 | 23.0 | 登记按钮最低字号并重放该按钮的字体指标 |
| `_case_configuration_valid` | `scripts/core/game_state.gd` | 40.3 | 2.0 | 核对案件及生成运行配置 |
| `measure` | `scripts/ui/viewport_metrics.gd` | 33.6 | 715.3 | 取当前视口度量并生成控件所属窗口的单位字典 |

### 放入证据（2 次）

| 函数 | 文件 | 自耗时 ms | 调用次数 | 工作 |
| --- | --- | ---: | ---: | --- |
| `_apply_style_overrides` | `scripts/ui/ui_units.gd` | 463.4 | 965.0 | 遍历覆盖项并将样式拷贝到当前视口单位 |
| `_apply_font` | `scripts/ui/ui_units.gd` | 457.8 | 455.5 | 投影字号、检查主题和写入控件字号 |
| `valid` | `scripts/ui/viewport_metrics.gd` | 190.8 | 1886.0 | 检查视口单位和 CSS 测量字段 |
| `build` | `scripts/divination/emergent_case_catalog.gd` | 153.0 | 1.0 | 重新读取运行规则、加载固定案件并构建本次存档的案件目录 |
| `_ensure_node` | `scripts/ui/ui_units.gd` | 151.3 | 981.0 | 递归扫描控件树并分发每个节点的单位处理 |
| `measure` | `scripts/ui/viewport_metrics.gd` | 49.0 | 1016.5 | 取当前视口度量并生成控件所属窗口的单位字典 |
| `_vector` | `scripts/ui/panel_materials.gd` | 30.6 | 303.5 | 解析纸面素材配置里的矢量字段 |
| `_case_configuration_valid` | `scripts/core/game_state.gd` | 28.0 | 2.0 | 核对案件及生成运行配置 |
| `public_view` | `scripts/divination/deduction_board.gd` | 27.9 | 3.0 | 从案件状态投影公开步骤、线索、候选项 |
| `_apply_button_asset` | `scripts/ui/panel_materials.gd` | 22.0 | 18.0 | 加载纸面样式资源并应用到各按钮状态 |

### 请下一位（1 次）

| 函数 | 文件 | 自耗时 ms | 调用次数 | 工作 |
| --- | --- | ---: | ---: | --- |
| `refresh` | `scripts/ui/case_flow.gd` | 431.4 | 2.0 | 刷新推理流程导航、动作按钮、内容页和布局 |
| `_apply_font` | `scripts/ui/ui_units.gd` | 365.1 | 396.0 | 投影字号、检查主题和写入控件字号 |
| `_refresh_slots` | `scripts/ui/case_board.gd` | 363.2 | 1.0 | 建立变化的推理格、候选按钮、印章和样式 |
| `build` | `scripts/divination/emergent_case_catalog.gd` | 318.4 | 2.0 | 重新读取运行规则、加载固定案件并构建本次存档的案件目录 |
| `_apply_style_overrides` | `scripts/ui/ui_units.gd` | 304.9 | 1083.0 | 遍历覆盖项并将样式拷贝到当前视口单位 |
| `font_floor` | `scripts/ui/ui_units.gd` | 201.0 | 23.0 | 登记按钮最低字号并重放该按钮的字体指标 |
| `valid` | `scripts/ui/viewport_metrics.gd` | 132.0 | 1311.0 | 检查视口单位和 CSS 测量字段 |
| `_ensure_node` | `scripts/ui/ui_units.gd` | 118.1 | 1096.0 | 递归扫描控件树并分发每个节点的单位处理 |
| `_refresh_evidence` | `scripts/ui/case_board.gd` | 106.8 | 1.0 | 创建证据卡和对应拖拽绑定 |
| `public_view` | `scripts/divination/deduction_board.gd` | 86.0 | 15.0 | 从案件状态投影公开步骤、线索、候选项 |

## 原因

- 局部控件新增会设置 `Main._units_dirty`。随后的首帧扫描整个场景，包括隐藏界面。提问与放入证据各检查约 960 个节点的样式。全局 `ui_scale` 只在视口变化时重算，反复发生的是现有控件上的单位、字号和样式处理。
- 案件面板外壳保持存在。首次进入咨询初始化推理格和证据卡，提问会按签名重建当前候选，放入证据会重建发生变化的格。步骤条每次刷新都重挂样式，部分布局调用在同一轮重复排队。
- 每次动作重新建立快照的案件目录。构建路径包含打开运行规则、读取并解析固定案件和案例编解码资源，提问与放入证据每次一轮，接待有两轮。
- 来客外观配置重复读取也能观察到，已有首位来客头像预热。本轮三个动作的前十项中无头像或纹理生成函数。同步加载资源不构成本样本的主要耗时来源。

## 改动与复测

### 案件控件按帧处理

新增和改样式的案件控件按实例 ID 合并，下一帧只处理这些控件。分辨率或 DPR 改变时继续全局应用单位。原生路径与案件以外的刷新保留原有触发条件。

用相同函数探针复测，第一问的样式检查从 970 次降到 30 次，第一格放入证据从 964 次降到 25 次。整树单位刷新在这五次普通动作及首次接待的探针窗口都没有发生。定位版指针到首帧，提问从 1,707–1,938 ms 降到 497–943 ms，证据从 2,222–2,898 ms 降到 1,107–1,714 ms，首次接待从 3,068 ms 降到 2,328 ms。探针版数字只用于归因，独立无探针比较见最终表。

### 复用已验证的案件运行资源

网页端以当前 authored catalog 内容识别缓存，只缓存验证成功的包内规则与固定案件。给调用方返回独立的数据副本和新的模型编解码器。候选存档的归属、记录、证明以及生成案目录仍逐次核验，原生开发路径仍读取当下资源。

单位处理改动之后再加入缓存，案件目录构建耗时的探针对照如下。这里计构建函数及其子调用，接待的两次构建取总和。整次点击的耗时另汇总，缓存项的目录收益不等同于整次点击收益。

| 操作 | 前 | 后 |
| --- | ---: | ---: |
| 提问 | 72.0–106.3 ms | 4.9–11.4 ms |
| 放入证据 | 92.2–200.8 ms | 5.2 ms |
| 请下一位 | 158.0 ms | 19.8 ms |
