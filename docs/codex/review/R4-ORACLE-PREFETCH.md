# 塔罗牌包后台预取

前台可操作、Godot 首帧绘制且 world 包挂载后，网页发起低优先级塔罗包请求。后台以 256 KiB 分块读取和校验，校验期间按帧让出。通过 SHA-256 校验的包留在当前会话的临时文件系统，进入翻牌后才挂载。进入时若传输仍在继续，「洗牌中…」会接用同一次请求及已有进度。后台静默重试一次，两次都失败后翻牌入口按原路径下载和重试。

## Chromium 实测

本机 Chrome 158.0.8127.37，1280×720，环回 HTTP，关闭 HTTP 缓存，同一 Godot 4.6.3 官方单线程 Web 导出，使用合成可选音乐包。手势经浏览器鼠标事件送入真实游戏画布。点击「去翻牌」的按下事件到首张牌控件可操作为计时区间，随后实点翻牌验证。

| 路径 | 点「去翻牌」前 | 等待 | Oracle 请求优先级与次数 |
| --- | --- | ---: | --- |
| 冷缓存 5 Mbps | 已收 15.84 / 24.31 MB，仍在下载 | 16.90 s | Low × 1 |
| 本地预取完成 | 已校验，待挂载 | 433 ms | Low × 1 |
| 本地截住后台请求 | 进入时显示等待，随后放行同一次请求 | 4.57 s（含截图等待） | Low × 1 |
| 本地两次后台 503 | 回到待下载，翻牌时按原路径请求 | 2.24 s | Low × 2、High × 1 |

5 Mbps 从导航起限速。路径为开门、新开店、关闭店规、world 就绪、听来意、三轮提问、去翻牌。world 就绪后一路继续，oracle 储备量为 65%。此读数来自本机限速环境。原始结果位于 `.tools/oracle-prefetch/acceptance/state.json`。

## 验证与文件

- Godot 加载与翻牌专项 431 项通过，0 失败。Web 单元专项 47 项通过，0 失败。合成音乐 Web 导出通过 527 项资源与分包检查。
- Chromium 新增四条路径均成功翻牌。原有测试还确认 world 未就绪时可以按需加载塔罗、继续旧档可进入翻牌、world 等待可取消和恢复、旧缓存清理后可以继续存档。
- 实现涉及 `scripts/ui/main.gd`、`scripts/ui/web_resource_packs.gd`、`data/ui/web_packs.json` 和 `web/boot.js`。浏览器测量在 `tests/web/web_oracle_prefetch.py`。产品行为记录在 `docs/features.md`。
- 1280×720 截图位于 `.tools/oracle-prefetch/acceptance/oracle-prefetch-waiting.png` 与 `.tools/oracle-prefetch/acceptance/oracle-5mbps-flipped.png`。
