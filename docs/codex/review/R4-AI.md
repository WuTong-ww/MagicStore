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
python -B tools/deploy_modelscope_app.py --web-build .tools/你的网页构建 --output .tools/modelscope-app
```

指定存有 `index.html` 的构建目录及一个新输出目录。生成目录根部有 `Dockerfile`、`requirements.txt`、`ms_deploy.json`，另含公开 `site/`、服务器模块和运行所需的数据。环境变量在启动时提供。线上部署时从该目录根部提交创空间文件，检查应用端口与运行日志，再对 `/` 和 `/api/dialogue` 做同源检查。上传前以实际导出核对魔搭单文件大小限制。[魔搭部署说明](https://modelscope.cn/skills/modelscope/modelscope-studio)

三项运行环境变量为 `DEEPSEEK_API_KEY`、`DEEPSEEK_BASE_URL`、`DEEPSEEK_MODEL`。缺少任一项时接口返回 `503 / AI_DISABLED`，网页仍可访问。上游使用 OpenAI 兼容的 `/chat/completions`。关闭思考模式沿用案件传输配置，上游明确拒绝该参数时移除并重试一次，记录 `THINKING_UNSUPPORTED`。生成温度为 0.6，每次模型调用最多请求 400 输出 token，返回结构化 JSON 并经过原网关审核。

单会话最多 6 次／滚动 60 秒、80 次／UTC 日。`MAGIC_AI_SITE_DAILY_LIMIT` 同时限制每天的对话请求数和上游模型调用数，默认各 1,500 次。分类、生成、审核及参数兼容重试分别占一次上游额度。达到任一限额或输入超过 120 字均回 `429`。SQLite 将当日计数留在创空间的 `/mnt/workspace/magicstore-ai`，适用于单实例跨进程重启；多实例部署时需要共享同一配额来源。总时限为 8 秒，玩家输入上限为 120 字。日志记请求计数、状态码、固定错误码和耗时。

**请策划核对价格。** 自备兼容接口的供应商与费率不可从公开材料确认。用 DeepSeek 官方 Flash 峰时价格作参照，1,500 × 400 = 600,000 输出 token，输出费用最高 0.72 美元／日。输入以官方峰时未命中缓存 0.30 美元／百万 token 另计，含系统提示和上下文。若平均每次上游调用有 2,000 个输入 token，总费用约 1.62 美元／日。这个示例的输入量是估算参数。[DeepSeek 官方模型及价格](https://api-docs.deepseek.com/quick_start/pricing/)

## 待接线

### HTTP 契约

魔搭版使用同源 `POST /api/dialogue`。设置 `Content-Type: application/json`，以 `X-Magic-Session-ID` 携带游戏启动时随机生成、同一游玩会话内复用的 ID，支持 16–128 位 ASCII 字母、数字、下划线和连字符。启用分支需要调整现有 transport 的 URL 规范化，保留同源相对路径。一次会话维持一个 ID，接口时限为 8 秒，遇到错误用本地对白或原文。

- 请求沿用 `http_dialogue_provider.gd` 的 `BODY_KEYS`。`npc`、`case_id`、`visit_id`、`input_text`、`topic_id`、`allowed_effects`、`current_dialogue`、`visible_history`、`allowed_intents`、`allowed_clue_ids`、`allowed_branch_ids`、`known_memories`、`safe_persona`、`relationship`、`dialogue_sources`、`custom_topics`。当前公开路由从服务端加载公开话题，请省略 `custom_topics`。需要先决线索解锁的既有话题由游戏走本地对白，待可信授权接线后再开放给模型。`npc` 为安全人物投影，`input_text` 为本轮字符串，`allowed_effects` 按 intent 映射到 `{"clue_ids": [], "branch_id": ""}`，其中保留 `clarify`。自由提问时 `topic_id` 传空字符串。此时分类只接收允许的话题标签及可见对话内容。
- 响应沿用 `REPLY_KEYS`。`reply_text`、`intent`、`clue_ids`、`needs_clarification`、`error_code`、`branch_id`、`followup_questions`、`mood`。成功为 `200 / X-Magic-Mode: online`，`error_code` 为空。`followup_questions` 的可选元素含 `topic_id`、`text`，`mood` 使用现有协议值。
- 回退为 `X-Magic-Mode: offline`。`503 / AI_DISABLED` 提示「AI 未启用」，`429 / RATE_LIMITED` 提示「客人有些累了」，`504 / UPSTREAM_TIMEOUT` 对应超时，`502 / UPSTREAM_INVALID_OR_UNAVAILABLE` 对应上游连接、输出或审核失败，`400 / INVALID_REQUEST` 对应请求边界错误。回退响应的 `intent` 为 `error`，`clue_ids` 为空。游戏使用状态和错误码选择本地路径。

### 四个调用点

| 调用点 | 建议 `allowed_intents` | 建议 `allowed_clue_ids` | 接线要求 |
| --- | --- | --- | --- |
| 案件「再问一句」 | `["clarify", "reveal_clue"]` | `[本案 followup_clue.clue_id]` | 三轮后开放一次可选追问，限 60 字。由服务端可信话题目录登记 `reveal_clue` 和本案触发方向。命中且客户端核验成功才经 `GameState.execute_action_async` 入板，保存后显示「你问到了点子上」。`clarify` 只显示回答。AI 不可用时隐藏输入框。 |
| 熟客开场白 | `["clarify"]` | `[]` | 用 `known_memories` 提供双方已共同获知的上案建议和结果简述。记录使用 `audience: "both"`、已有 `kind` 和简短 `text`，选择无案情效果的 `clarify` 或本地开场白。 |
| 小委托「随便聊聊」 | `["clarify", "recommend_item"]` | `[]` | `recommend_item` 需要两端确认商品字段扩展。建议请求新增 `allowed_item_ids`，响应新增 `item_id`。客户端核对当前柜中有货及本轮允许清单，通过后高亮。 |
| 次日来信润色 | `["clarify", "polish_letter"]` | `[]` | 结果由本地规则决定。`polish_letter` 需要可信的来信模式，仅用本次已获准交付的原稿和公开人物口吻。审核发现内容变化或服务失败则发原文。 |

`reveal_clue`、`recommend_item`、`polish_letter` 的可信目录和效果约束待接入。开发时先为模型提供已披露资料与触发方向，由规则决定是否授权追问线索；线索正文可在本地按 ID 展开。模型只提出对白或允许的意图，推理、评分、结局和存档由游戏规则处理。

### `followup_clue` 建议结构

```json
{
  "followup_clue": {
    "clue_id": "<本案唯一线索 ID>",
    "trigger_hint": "<只描述追问方向的简短条件>",
    "statement": "<客人可披露的现有剧本原文>"
  }
}
```

每案登记一条，并在 `docs/story/round4_script.md` 标出原文位置。后续校验 ID 唯一、字段非空、线索来自已写剧本且无法从已有三轮按钮获得。`statement` 在授权前留在游戏数据。追问线索只用于加分，五案常规三格保持可解。


## 本机验收

Python 网关与部署 157 项通过，0 失败。本地假模型覆盖环境变量缺失、并发限流、每日额度、超时与容量释放、非法 intent／线索、先决条件、独立审核、思考参数兼容和密钥回显防护。打包后的模块以 7860 端口运行，本地验证首页、Wasm 类型和未启用响应，共 3 项通过。

Godot 4.6.3 的 provider／HTTP 子集最终 6 个目标通过，计 822 项检查。两个 provider 目标初跑缺少快照，补跑原事务目标生成快照（56 项检查通过）后重跑通过。按本次任务范围执行专项测试。

当前本机缺少三项真实模型环境变量，跳过 20 条实测。Docker 容器构建和魔搭线上启动留待部署任务验证。

## 静态文件预压缩

本地部署工具使用 Node.js 为 .wasm、.pck 和 .js 生成 Brotli 与 gzip 副本。服务按请求权重协商编码，同权重优先 Brotli。响应保留原始媒体类型，写入 Content-Encoding、所选文件的 Content-Length 与 Vary。静态文件写入的空闲超时为 60 秒，对话限时为 8 秒。

用 `69c75e7` 上的游戏构建测量冷缓存首屏，统计到「开门」按钮可点击为止的 11 个相同响应体。原始文件 54,244,354 字节，Brotli 22,333,402 字节，gzip 24,383,138 字节，分别节省 58.83% 和 55.05%。独立网关包重测 Brotli 得到相同字节数，49 个静态文件逐一核对 SHA-256。
