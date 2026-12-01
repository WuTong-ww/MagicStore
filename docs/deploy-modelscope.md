# 魔搭创空间部署

## AI 版上线步骤

1. 下载拟上线提交在 `codex/round4` 上对应的 GitHub Actions「Round4 Pages preview」运行的 `modelscope-ai-web` artifact。普通推送同时发布预览并上传该产物。仅需要 AI 产物时，可手动触发并启用 `modelscope_ai`。演练使用手动运行 #15 的产物，提交为 `47079f0b403d78db75baf7a21c9db680fa23bf63`。解压到 `D:/ms-deploy/ci-artifacts/modelscope-ai-web`，确认 `index.html` 和 `build-info.json` 直接位于该目录。核对 CI 提交对应拟上线的代码，清单显示 `variant=modelscope_ai`、`deployment=modelscope`、`music_included=true` 和 `music_fixture=false`，并登记配乐 PCK 的文件名与 SHA-256。[演练运行 #15](https://github.com/WuTong-ww/MagicStore/actions/runs/46654116149)
2. 在装有 Python 和 Node.js 的电脑上，使用与 CI 游戏代码一致的 round4 工作树组装到尚未存在的目录。

   ```powershell
   python -B D:/MagicStore-deploy/tools/deploy_modelscope_app.py --web-build D:/ms-deploy/ci-artifacts/modelscope-ai-web --output D:/ms-deploy/app-rehearsal
   ```

   工具为每个 `.wasm`、`.pck`、`.js` 生成 `.br` 与 `.gz`，并保留原文件。检查三种文件都已打包。

3. 在魔搭仓库记下当前静态版提交号、创空间类型和入口设置。将部署目录中的 `Dockerfile`、`README.md`、`requirements.txt`、`ms_deploy.json`、`server/`、`data/` 和 `site/` 放在仓库根目录。保留仓库已有的 `.gitattributes`、`.gitignore` 和平台管理文件。按旧包清单移除根目录过时的 `index.html`、旧脚本和服务工作线程、旧 `.pck/.wasm` 及其旧配图。新网页和授权文件随 `site/` 提交。
4. 在魔搭仓库检查单个文件大小与 `git check-attr filter -- <文件路径>`。按平台规则，超过 100 MB 的文件走 Git LFS。本次演练包最大单文件是 37,700,666 字节的 `site/index.wasm`，没有文件因大小必须走 LFS。现有规则匹配的文件按原规则提交，其他文件走普通 Git。应新增的 LFS 规则按实际超限路径登记，并用 `git lfs ls-files` 复核。[魔搭创空间部署参考](https://modelscope.cn/skills/modelscope/modelscope-studio)
5. 普通推送魔搭仓库后，在「设置 → 部署设置」改为 Docker，端口保留 7860。若平台要求完成账号绑定与实名认证，按创空间提示操作。在「设置 → 环境变量 → 密文管理」保留 `DEEPSEEK_API_KEY`、`DEEPSEEK_BASE_URL`、`DEEPSEEK_MODEL` 三项密文，按本次约定保留 `DEEPSEEK_MODEL=deepseek-v4.1-flash`。重新部署后，在运行日志里确认服务监听 `0.0.0.0:7860`。[Docker 创空间说明](https://modelscope.cn/docs/studios/docker)
6. 打开创空间，核对 `/build-info.json` 的 Git 提交、AI 变体和配乐清单。用新浏览器会话点「开门」，创建独立测试存档并接待首位客人，确认配乐和固定问题。访问 `GET /api/status`，确认 `configured: true`、`missing: []` 和 `upstream: "ok"`。探针单次最多生成 1 个 token，每十分钟最多发起一次实际请求，其余请求返回缓存结果。`not_checked` 表示尚无可用的探测结果。完成三轮固定提问后提交一次追问，确认实际收到回复且游戏能继续。
7. 需要回退时，用记录的静态版提交恢复原发布文件，提交并普通推送回退。在「设置 → 部署设置」切回原静态类型并重新部署，检查首页、开门及本地剧情。魔搭 AI 版使用 `MagicStoreModelScopeAI` 独立存档，切回静态版后从原静态版存档目录继续。

演练阶段只验证 CI 构建和本机启动。正式推送及创空间设置由策划执行。
