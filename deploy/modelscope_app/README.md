# 零点杂货铺

在魔搭创空间的部署设置中选 Docker，应用监听 0.0.0.0:7860。Dockerfile 以 Python 模块 server.web_app 为入口，容器运行只依赖 Python 标准库。网页文件位于 site/。本地打包时用 Node.js 自带的 zlib 生成 .wasm、.pck、.js 的 Brotli 和 gzip 副本。服务端按客户端可接受的编码提供文件，权重相同时优先 Brotli。

在创空间「设置 → 环境变量 → 密文管理」保留现有的 DEEPSEEK_API_KEY、DEEPSEEK_BASE_URL 和 DEEPSEEK_MODEL。模型建议值为 deepseek-v4.1-flash-1017，以供应商实际支持的 ID 为准。三项都要填写，否则游戏文件仍可访问，对话接口会提示「AI 未启用」。

可选环境变量 MAGIC_AI_SITE_DAILY_LIMIT 默认 1500。容器把 UTC 每日用量写入 /mnt/workspace/magicstore-ai，用于跨重启保留配额。
