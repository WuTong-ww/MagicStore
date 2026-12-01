# 第四轮网页 AI 对话网关

## 魔搭创空间

魔搭提供 Gradio、Streamlit、Static 和 Docker。选择 Docker 后，自定义 Python 进程在同一个 `0.0.0.0:7860` 上提供游戏文件和 `/api/dialogue`。Docker 空间以仓库根目录 `Dockerfile` 的 `ENTRYPOINT` 启动，本包入口是 `python -B -u -m server.web_app`。`requirements.txt` 声明标准库依赖。魔搭 Docker 当前需要绑定阿里云账号并完成实名认证。[Docker 创空间](https://modelscope.cn/docs/studios/docker) · [魔搭部署工具文档](https://github.com/modelscope/modelscope-skills/tree/main/skills/ms-studio-deploy)

在创空间「设置 → 部署设置」把应用部署框架设为 Docker。若界面有免费规格，选择 2 vCPU／16 GB。免费实例空闲会休眠，访问时会唤醒。公开文档未给统一的休眠时长。使用「设置 → 环境变量 → 密文管理」保留三项现有设置，运行时注入容器。魔搭教程示例允许轻量应用调用外部推理 API，未见对 Docker 空间到特定域名的出站保证。实际部署后须检查私有兼容接口的连接。[创空间入门](https://modelscope.cn/posts/434564) · [魔搭社区作品托管说明](https://modelscope.cn/posts/437204)

公开资料中的魔搭模型 ID：

| 模型 ID | 模式与证据 |
| --- | --- |
| `deepseek-ai/DeepSeek-V3-0324` | V3 非推理模型库条目，当前在线推理状态待核对。[魔搭模型卡](https://modelscope.cn/models/deepseek-ai/DeepSeek-V3-0324) |
| `deepseek-ai/DeepSeek-V3.2` | 可用非思考或思考模式，列在魔搭官方客户端的离线清单中。[DeepSeek 发布说明](https://api-docs.deepseek.com/news/news251201/) · [魔搭客户端清单](https://github.com/modelscope/hermes-modelscope-api#fallback-model-catalog) |
| `deepseek-ai/DeepSeek-R1-0528` | R1 推理模型，列在魔搭官方客户端的离线清单中。[DeepSeek 发布说明](https://api-docs.deepseek.com/news/news250528/) · [魔搭客户端清单](https://github.com/modelscope/hermes-modelscope-api#fallback-model-catalog) |
| `deepseek-ai/DeepSeek-V4.1-Flash` | 如日后选用魔搭 API-Inference，可先核对这个支持非思考模式的型号。[魔搭模型卡](https://modelscope.cn/models/deepseek-ai/DeepSeek-V4.1-Flash) · [DeepSeek 模型说明](https://api-docs.deepseek.com/news/news260910/) |

模型卡与离线清单能确认 ID。本次调研使用公开文档，模型的在线推理权限和可用量留待实际账号确认。当前网关使用策划自备的兼容服务，部署模板推荐 `DEEPSEEK_MODEL=deepseek-v4.1-flash-1017`。DeepSeek 官方直连接口使用的别名是 `deepseek-flash`。[DeepSeek 官方模型及价格](https://api-docs.deepseek.com/quick_start/pricing/)

## 本地部署包与限额

```powershell
python -B tools/web_build.py --variant modelscope_ai --attempt studio
python -B tools/deploy_modelscope_app.py --web-build .tools/r3-web/builds/modelscope_ai-optimized-studio/output --output .tools/modelscope-app
```

指定存有 `index.html` 的构建目录及一个新输出目录。生成目录根部有 `Dockerfile`、`requirements.txt`、`ms_deploy.json`，另含公开 `site/`、服务器模块和运行所需的数据。环境变量在启动时提供。线上部署时从该目录根部提交创空间文件，检查应用端口与运行日志，再对 `/` 和 `/api/dialogue` 做同源检查。上传前以实际导出核对魔搭单文件大小限制。[魔搭部署说明](https://modelscope.cn/skills/modelscope/modelscope-studio)

魔搭网页包沿用公开版裁剪与 PCK 检查，并用独立的 `MagicStoreModelScopeAI` 浏览器存档目录。仅此变体加载同源对话脚本。脚本固定访问当前页面站点的 `/api/dialogue`，拒绝重定向，省略浏览器凭据，8 秒中止请求。可信话题目录和模式提示词由 Docker 包的服务端读取。

三项运行环境变量为 `DEEPSEEK_API_KEY`、`DEEPSEEK_BASE_URL`、`DEEPSEEK_MODEL`。缺少任一项时接口返回 `503 / AI_DISABLED`，网页仍可访问。上游使用 OpenAI 兼容的 `/chat/completions`。关闭思考模式沿用案件传输配置，上游明确拒绝该参数时移除并重试一次，记录 `THINKING_UNSUPPORTED`。生成温度为 0.6，每次模型调用最多请求 400 输出 token，返回结构化 JSON 并经过原网关审核。

单会话最多 6 次／滚动 60 秒、80 次／UTC 日。`MAGIC_AI_SITE_DAILY_LIMIT` 同时限制每天的对话请求数和上游模型调用数，默认各 1,500 次。分类、生成、审核及参数兼容重试分别占一次上游额度。达到任一限额或输入超过 120 字均回 `429`。SQLite 将当日计数留在创空间的 `/mnt/workspace/magicstore-ai`，适用于单实例跨进程重启；多实例部署时需要共享同一配额来源。总时限为 8 秒，玩家输入上限为 120 字。日志记请求计数、状态码、固定错误码和耗时。

**请策划核对价格。** 自备兼容接口的供应商与费率不可从公开材料确认。用 DeepSeek 官方 Flash 峰时价格作参照，1,500 × 400 = 600,000 输出 token，输出费用最高 0.72 美元／日。输入以官方峰时未命中缓存 0.30 美元／百万 token 另计，含系统提示和上下文。若平均每次上游调用有 2,000 个输入 token，总费用约 1.62 美元／日。这个示例的输入量是估算参数。[DeepSeek 官方模型及价格](https://api-docs.deepseek.com/quick_start/pricing/)

## 游戏接线

### HTTP 契约

魔搭版使用同源 `POST /api/dialogue`。设置 `Content-Type: application/json`，以 `X-Magic-Session-ID` 携带游戏启动时随机生成、同一游玩会话内复用的 ID，支持 16–128 位 ASCII 字母、数字、下划线和连字符。魔搭导出固定使用同源相对路径，启动后先发 `HEAD /api/dialogue`。接口配置完整时响应 204，缺少配置时响应 503。探测使用同一路径且只读。一次会话维持一个 ID，接口时限为 8 秒，遇到错误用本地对白或原文。

- 请求沿用 `http_dialogue_provider.gd` 的 `BODY_KEYS`。`npc`、`case_id`、`visit_id`、`input_text`、`topic_id`、`allowed_effects`、`current_dialogue`、`visible_history`、`allowed_intents`、`allowed_clue_ids`、`allowed_branch_ids`、`known_memories`、`safe_persona`、`relationship`、`dialogue_sources`、`custom_topics`。当前公开路由从服务端加载公开话题，请省略 `custom_topics`。需要先决线索解锁的既有话题由游戏走本地对白，待可信授权接线后再开放给模型。`npc` 为安全人物投影，`input_text` 为本轮字符串，`allowed_effects` 按 intent 映射到 `{"clue_ids": [], "branch_id": ""}`，其中保留 `clarify`。自由提问时 `topic_id` 传空字符串。此时分类只接收允许的话题标签及可见对话内容。
- 响应沿用 `REPLY_KEYS`。`reply_text`、`intent`、`clue_ids`、`needs_clarification`、`error_code`、`branch_id`、`followup_questions`、`mood`。成功为 `200 / X-Magic-Mode: online`，`error_code` 为空。`followup_questions` 的可选元素含 `topic_id`、`text`，`mood` 使用现有协议值。
- 回退为 `X-Magic-Mode: offline`。`503 / AI_DISABLED` 提示「AI 未启用」，`429 / RATE_LIMITED` 提示「客人有些累了」，`504 / UPSTREAM_TIMEOUT` 对应超时，`502 / UPSTREAM_INVALID_OR_UNAVAILABLE` 对应上游连接、输出或审核失败，`400 / INVALID_REQUEST` 对应请求边界错误。回退响应的 `intent` 为 `error`，`clue_ids` 为空。游戏使用状态和错误码选择本地路径。

四类游戏调用使用 `dialogue_mode`。小委托额外发送 `allowed_item_ids`，审核后的推荐返回 `item_id`。来信发送规则已批准交付的 `letter_text`。游戏只展示网关成功返回并通过本地白名单校验的结果。

### 四个调用点

| 调用点 | `allowed_intents` | `allowed_clue_ids` | 接线要求 |
| --- | --- | --- | --- |
| 案件「再问一句」 | `["clarify", "reveal_clue"]` | `[本案 followup_clue.clue_id]` | 三轮后开放一次可选追问，限 60 字。由服务端可信话题目录登记 `reveal_clue` 和本案触发方向。命中且客户端核验成功才经 `GameState.execute_action_async` 入板，保存后显示「你问到了点子上」。`clarify` 只显示回答。AI 不可用时隐藏输入框。 |
| 熟客开场白 | `["clarify"]` | `[]` | 用 `known_memories` 提供双方已共同获知的上案建议和结果简述。记录使用 `audience: "both"`、已有 `kind` 和简短 `text`，选择无案情效果的 `clarify` 或本地开场白。 |
| 小委托「随便聊聊」 | `["clarify", "recommend_item"]` | `[]` | 网关按 `allowed_item_ids` 校验 `item_id`。游戏保存聊天回执后再次核对柜中商品，回到委托页时高亮，交付仍由玩家确认。 |
| 次日来信润色 | `["clarify", "polish_letter"]` | `[]` | 结果由本地规则决定。`polish_letter` 仅用本次已获准交付的原稿和公开人物口吻。审核发现内容变化或服务失败则发原文。 |

服务端从公开目录读取已配置的方向和线索 ID。追问分类与审核只接收可见资料，线索正文由游戏在保存后按 ID 展开。用现有动作回执记住单次追问、熟客开场和来信展示文本。原稿、结案与三格计分走现有规则，存档结构沿用 schema 18。

### `followup_clue` 数据结构

```json
{
  "followup_clue": {
    "clue_id": "<本案唯一线索 ID>",
    "trigger_hint": "<只描述追问方向的简短条件>",
    "statement": "<客人可披露的现有剧本原文>"
  }
}
```

五案各登记一条，原文来源见 `docs/story/round4_script.md`。固定案件校验检查字段、唯一 ID 及与公开目录的一致性。`statement` 只留在游戏数据。加分线索显示在推理手记，普通三格仍走原有证据。


## 服务端并行分支的验收

Python 网关与部署 157 项通过，0 失败。本地假模型覆盖环境变量缺失、并发限流、每日额度、超时与容量释放、非法 intent／线索、先决条件、独立审核、思考参数兼容和密钥回显防护。打包后的模块以 7860 端口运行，本地验证首页、Wasm 类型和未启用响应，共 3 项通过。

Godot 4.6.3 的 provider／HTTP 子集最终 6 个目标通过，计 822 项检查。两个 provider 目标初跑缺少快照，补跑原事务目标生成快照（56 项检查通过）后重跑通过。按本次任务范围执行专项测试。

当前本机缺少三项真实模型环境变量，跳过 20 条实测。Docker 容器构建和魔搭线上启动留待部署任务验证。


## 游戏接线验收

- Python 网关及打包 166 项通过。浏览器传输 3 项、Godot 传输 27 项通过。Chrome WebAssembly 使用同一个随机会话 ID 实测并发来信的乱序回包，取消进行中的闲聊时不会保存对话。
- 本地白名单 15 项、游戏事务 82 项、正常剧情熟客开场 296 项检查通过。覆盖追问命中、未命中、离线翻牌、越权与存盘失败、回执重试和读档、小委托库存保护、在线闲聊取消、来信审核失败回退。
- 魔搭专用实际导出依次通过导入、生产导出和 PCK 冒烟。网页输出 121,842,241 字节，其中 PCK 80,036,608 字节。本地部署目录 `.tools/modelscope-app-step2` 通过 7 项检查，包含配置完整时的 HEAD 204、未配置时的 HEAD 503 和公开包边界。
- Godot 原生追问界面检查 26 项通过，覆盖 1280×720、1920×1080 和 1280×529 紧凑版面。截图位于 `.tools/c-ui-captures/modelscope-followup-*`，含追问输入和命中后的回复。
- 抽屉默认项、标题布局、响应式窗口、笔记本跨页、剧情阅读页、人物命名界面和事件笔记本在未接线的 `182abc6` 上分别复现 6、20、25、2、2、1 和 1 条失败。商店商品页、场景动效和商品素材测试分别复现 2、5、29 条失败。C7 图形检查缺少 26 份制作原图。直接运行标准商店图形脚本在报出 C7 后超时，已输出两种尺寸的咨询截图。
- 旧版外壳、场景纸面和咨询宽度的回归分别复现 7、12、2 条失败。前台热点、生成角色界面和风格报告窗口各复现 1 条失败。
- Chrome 启动实际打包的游戏，AI 启用和停用各通过 1 组检查。两组均正常加载 WebAssembly 并访问同源 HEAD，启动期间没有发送模型 POST。
- 全量执行早期的熟客脚本在结局前结束，未覆盖实际回访。补齐该场景后单独重跑为 296 项通过。音频 Python 测试初跑缺少 `pyloudnorm`，复用主工作区已有依赖后重跑 3 项通过。美术组初跑的 25 项失败均来自 Pillow 9.4.0 缺少 `Image.getbbox(alpha_only=...)`，改用 Pillow 13.0.0 重跑受影响的两组后 41 项通过。网页隐藏对白的头像合成断言在基线上同样复现。
- `run.ps1 -Test` 已跑完，251 个目标中 229 个通过、22 个失败。19 个失败目标在接线前基线上复现，其余三个已用修正后的场景或依赖单独重跑通过。普通预览版的真实导出和字体验收也通过，包内未加载魔搭传输脚本。完整回执在 `.tools/test-runs/test_8171096885fd4a94a84351ee2b430035/summary.json`。全量验收仍为红，游戏接线保留在本地 `codex/r4-ai-game`，未提交或推送。
- 烟测发现，第三轮刚结束后读档会默认进入翻牌页。在线且追问仍可用时改为先打开提问页。该回归先失败，修复后 82 项游戏事务检查通过，原生紧凑流程 220 项通过。按相同 Python 3.11 加载隔离目录里的 Pillow 11.3.0，完整美术组 351 项全部通过。
- 对修复后实际导出的 WebAssembly 游戏用 Chrome 完成三种端到端验收。命中时审过的线索 ID 写入 IndexedDB，未命中只保存回复，停用时直接翻牌并保存。启用的两条路径依次经过真实同源网关和本机模拟模型的分类、生成及审核，均未向模型发送线索原文。最新魔搭包在 `.tools/modelscope-app-step2-resume`，PCK 为 80,036,656 字节。普通预览版重新导出并通过 11 项检查。

## 接合第四轮集成分支

第一份集成候选以 `bc959e3` 为基线，合入接线补丁后保留手机横屏布局、结局和网页分包。魔搭传输脚本只进入 `modelscope_ai`，各分包通过公开内容排查，服务端提示词和可信线索索引留在服务端。

- Python 网关及打包 166 项通过。Godot 传输 27 项、请求规则 15 项、游戏事务 82 项、实际剧情熟客开场 302 项、较早 schema 18 存档的读取、追问与再读档 6 项通过。
- 普通手机横屏流程 155 项、AI 手机触控 23 项、桌面与紧凑追问画面 27 项通过。手机 844×390 实机点击后成功写入线索，可以继续翻牌。
- 魔搭实际分包导出通过导入、导出、核心包、资源清单和延迟包检查。整包 94,343,208 字节，核心 PCK 15,688,704 字节。组装目录为 `.tools/modelscope-app-step2-integrated`。普通预览分包也通过五阶段导出检查。
- 新基线的商店图形目标仍在 C7 来源检查处停止。检查登记的 26 个本地 G4 原图路径均缺失，候选保持本地未提交。上面的 251 个目标统计来自合并前的完整回执。
- 最新魔搭分包在 Chrome 打开旧档并进入提问页，通过同源网关与本机模拟模型完成分类、生成和审核。浏览器 IndexedDB 写入线索回执并保持 schema 18。普通预览的同一存档可直接进入翻牌，浏览器未发对话请求。

### 晨间来信与开门热修复

本地候选以 `7000055` 为基线，接入开门加载进度和次日晨间送达的回信。次日动作保存规则批准的原稿、事件和关系记忆，同时在该动作的回执中保存审核通过的展示文本。确认读信会保留已经显示的版本。较早的晨间存档如果到读信时才首次投递，仍可在该动作中润色。模型推荐值跟随远端 AI 分支更新为 `deepseek-v4.1-flash-1017`。

Godot 的 AI 游戏事务、完整熟客剧情、日循环和案件回信分别通过 95、302、92 和 95 项检查。网关和打包通过 170 项，网页构建策略和浏览器传输测试分别通过 14 和 3 项。1280×720 与 1920×1080 的追问画面来自该基线的 17 项图形专项。商店图形目标仍报 C7 来源检查失败，旧外壳无障碍标签目标仍有 4 条回归失败。

### 画布弹层与小委托感谢信

候选接合了 `69c75e7` 的画布弹层和小委托邮件。魔搭设置说明在新画布弹层内显示，普通网页沿用新弹层的设置内容。已完成交易的感谢信首次出现时，提供给网关的信件正文来自已提交的交易回执。审核通过的文字随进入次日的动作回执保存。确认读信和读档使用已保存的展示文本，交易和原稿仍由现有数据重建。

游戏接线、小委托、画布弹层、熟客完整剧情和追问截图分别通过 97、89、265、302 和 17 项检查。直接运行商店图形脚本通过 1,463 项、失败 1 项，生成 22 张截图。唯一失败是 C7 来源断言，最新候选按现有登记检查，26 个所需本地原图文件均缺失。可将同名文件与本地 `.tools/c7-originals.tsv` 中的 SHA-256 对照。旧版外壳的 126 项检查中有 4 项失败，仍为头部无障碍标签断言。

## 魔搭首屏预压缩

运行 `tools/deploy_modelscope_app.py` 的本机需要 Node.js。打包器为 .wasm、.pck、.js 生成 Brotli 和 gzip 副本并保留原始文件。容器通过原始路径选择响应，按编码权重协商，同权重先选 Brotli。GET 与 HEAD 返回所选编码的 Content-Encoding、原始媒体类型、实际 Content-Length 和 Vary。静态文件的套接字写入超时为 60 秒，对话限时为 8 秒。慢读客户端的回归测试确认静态文件能完整传输。 [HTTP 编码协商规范](https://www.rfc-editor.org/rfc/rfc9110.html#name-accept-encoding)

在冷缓存 Chrome 中测量同一个 `69c75e7` 网页构建，统计「开门」首次可点击前已完成的 11 个同源响应体。三次使用相同的资源清单，包含 favicon。世界及塔罗包在点击开门后获取。字节数仅为响应体。

| 编码 | 首屏字节 | 节省 |
| --- | ---: | ---: |
| 原始文件 | 54,244,354 | 0% |
| Brotli | 22,333,402 | 58.83% |
| gzip | 24,383,138 | 55.05% |

最大的单项节省来自 index.wasm，原始 37,700,666 字节，Brotli 7,510,532 字节，gzip 9,471,510 字节。汇总位于 `.tools/modelscope-first-screen/comparison.json`。10 个原文件的 20 个压缩副本均通过解压 SHA-256 对照。

本地的最新可部署目录为 `.tools/modelscope-app-step2-latest`。冷启动测量使用该目录。

在上一份 `7000055` 候选上，Chrome 以 Brotli 完整接收首案实际请求的核心包与世界包，在同源假模型下通过追问并写入 IndexedDB，随后翻开第一张牌。首案的牌面已在核心包内。独立 HTTP 测试确认塔罗延迟包的 Brotli 和 gzip 响应头正确，响应体与已验过的压缩文件一致。验收记录位于 `.tools/modelscope-compressed-playthrough-final/verified.json`。

## 专用工作树集成

网关预压缩分支已推送至 `0513514f2be07f21384d302a0dceea5d9433cd93`，独立网关与打包通过 161 项测试。模型标识 `deepseek-v4.1-flash-1017` 来自该分支的 `c966349`。专用集成工作树使用 `codex/r4-ai-integrate`，并接合 `f81f119` 的顶栏、加载文案和来源审计规则。

使用 `scripts/dev/export-web.ps1 -Variant modelscope_ai -Attempt queued-integration` 通过导入、导出、核心包、运行资源及延迟包检查。导出清单记录 `modelscope_ai`、部署类型 `modelscope` 和独立存档目录 `MagicStoreModelScopeAI`。三个编码均在冷缓存 Chrome 中测量到「开门」可点击，覆盖同样的 11 个已完成响应体。

| 编码 | 首屏字节 | 节省 |
| --- | ---: | ---: |
| 原始文件 | 54,247,311 | 0% |
| Brotli | 22,336,292 | 58.83% |
| gzip | 24,385,701 | 55.05% |

10 个资源的 20 个压缩副本均与原始内容通过解压 SHA-256 对照。

**既有失败**  `tests/ui/hotfix2_clicks.gd` 在 1024×528 的「小委托开场不被操作反馈覆盖」断言失败。集成工作树与未接入网关的 `f81f119` 对照各执行 412 项，均复现同一条失败。策划已将这项交给 `codex/r4-initperf`，并确认本次继续其余 Standard 验收及推送流程。此处的运行代码与断言保留远端版本。

商店图形脚本单独执行通过 1,978 项，生成 30 张截图。普通预览构建保留 `MagicStorePreviewR3` 存档，页面和文件目录均未加载魔搭传输脚本。魔搭集成包在 Chrome 中打开既有 schema 18 存档，以本机模拟模型完成分类、生成和审核，随后将追问线索保存到 IndexedDB 并翻开第一张牌。

## 此前的全量回归

预压缩改动前启动的 `run.ps1 -Test` 已跑完，255 个目标中 251 个通过、4 个失败，运行器无错误。商店的无头和图形目标均停在同一个 C7 断言，商品素材的失败也来自这批缺失原图。第四个失败是旧版外壳的 4 条无障碍标签断言。三个无头失败目标逐条与 `bc959e3` 的未接线对照相同。独立的压缩与打包复测结果见上节。

本机按登记的 SHA-256 检索了 7 处工作区或生成目录的 8,422 张 PNG、1,767 个 Git 历史 PNG 对象、本地 LFS 缓存和两个发行归档。26 张 G4 制作原图均未找到。没有更改来源清单或测试判定，候选仍未提交。

全量回执位于 `.tools/test-runs/test_8747ae2331e84248ad36c6e1ba702e71/summary.json`。
