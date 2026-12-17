# Aether Chat

一款用 [AetherLang](https://github.com/J-x-Z/AetherLang) 编写的 macOS 客户端。适合把代码、推导或实验结果交给 GPT-6.3 Astra 做一次独立复核。

**[下载 Aether Chat 1.4.0 · Apple 芯片版 DMG](https://github.com/J-x-Z/aether-chat/releases/download/v1.4.0/Aether-Chat-1.4.0-macOS-arm64.dmg)**　·　[校验值与发行说明](https://github.com/J-x-Z/aether-chat/releases/tag/v1.4.0)　·　[Fallenstar.Studio](https://fallenstar.studio/)

需要 Apple 芯片、macOS 14 或更高版本，以及你自己的 OpenAI API 密钥和对应模型权限。界面为简体中文。此独立项目使用本地临时签名，尚未通过 Apple 公证，首次启动可能受到 macOS 限制。

![Aether Chat 默认深色主题下的新对话窗口](docs/night.png)

## 安装和使用

1. 下载 DMG，打开后把 Aether Chat 拖进「应用程序」。不需要安装 AetherLang 或 Codex。
2. 从「应用程序」启动。若系统无法验证开发者，请先核对下载来源与下方校验值，再阅读 [Apple 的打开说明](https://support.apple.com/zh-cn/102445)。仅在信任此版本时为该应用单独放行。
3. 点击右上角「设置 API 密钥」或按 `⌘,`。在系统安全输入框中粘贴密钥。勾选保存到这台 Mac 的钥匙串，或取消勾选以仅在本次运行时使用。请勿将密钥贴进聊天框。
4. 选择「复核代码」「检查论证」或「验算结果」，填入材料后发送。点击回复旁的 token 数可查看输入、输出、缓存、推理用量，以及提交时的速率余量。赠送额度余额另见侧栏。

从旧版升级会保留本地历史记录。1.4 使用独立的钥匙串条目，升级后请在应用内重新设置密钥。应用不会删除旧版条目。

下载后用终端计算 SHA-256，与[本版的 SHA256SUMS](https://github.com/J-x-Z/aether-chat/releases/download/v1.4.0/SHA256SUMS) 比较。

```sh
shasum -a 256 "$HOME/Downloads/Aether-Chat-1.4.0-macOS-arm64.dmg"
```

## 工具和附件

点击输入框下方的「工具」调整当前对话。小数字表示已启用的工具数。新对话默认启用联网搜索、图片生成和代码解释器。Astra 按需决定是否使用，具体权限及费用取决于你的 API 项目和[计费规则](https://developers.openai.com/api/docs/pricing/)。

![在工具面板中选择本机或云端计算，设置联网、文档、视频和 MCP](docs/tools.png)

| 工具 | 使用方式 |
| --- | --- |
| 联网搜索 | 请求核对近期信息，点击回复中的来源查看原文。 |
| 图片生成 | 描述要生成的图片，或从回形针按钮添加参考图。结果可预览和保存为 PNG。 |
| 代码解释器 | 添加数据文件，要求在云端运行 Python、分析数据或制作图表。及时保存容器中的生成文件。 |
| 本机完全访问 | 手动开启后，以当前 Mac 登录账号在本机运行命令。仅限该对话，详见下节。 |
| 托管 Shell | 在「云端计算」中切换。它和代码解释器只能选一个，均使用禁用外网的云端容器，无法访问 Mac 的终端。 |
| 文件检索 | 添加 PDF 等文档建立临时索引，或填入已有向量库 ID。 |
| 视频理解 | 添加 MP4，再指定需要核对的片段或时间点。 |
| MCP 服务器 | 可选「OpenAI 文档」或可信的远程 HTTPS 服务器。调用前在原生窗口核对目标和参数，逐项允许或拒绝。 |
| 工具搜索 | 连接 MCP 后默认开启，按需查找该服务器提供的工具。 |

每个对话最多添加 8 个文件，合计 192 MB。单个 MP4 上限 128 MB，其他文件 32 MB。附件在发送时上传到 OpenAI，文件设置为 48 小时后过期，临时索引在最后使用 1 天后过期。移除附件会停止后续引用，不会立即删除已上传的副本。断开向量库不会删除已有知识库。

## 在自己的 Mac 上运行命令

「本机完全访问」**默认关闭**。要在此 Mac 上检查环境、修改项目或构建程序，打开「工具 → 本机完全访问 → 开启…」，阅读系统对话框后选择「开启完全访问」。从下一条消息起，Astra 可以通过 [本机 Shell](https://developers.openai.com/api/docs/guides/tools-shell) 直接执行命令。可先让它运行 `pwd` 和 `aethc -V`。本机编译需要本机已安装相应的工具链。

- **权限范围**与当前登录账号及应用的 macOS 权限有关。每条命令都从个人目录或「更改目录…」选择的起始目录启动。这个目录只决定起点。命令可以访问其他路径、修改或删除文件、启动程序和联网，执行前不会逐条确认。不会自动获得管理员权限或绕过 macOS 隐私控制。
- **命令和输出会传给 OpenAI**，可能包含私人信息。应用会尝试遮盖常见密钥，无法保证识别所有秘密。网页、附件和工具输出可能诱导模型执行危险操作。请只在可信任务中开启。多次调用的 token 数合并显示在一条回复中。
- 展开回复中的「本机 Shell」查看命令首行摘要和退出状态。**点击输入框上方的橙色标签**即可撤销权限，并停止当前本机任务。停止无法撤销已发生的更改，单独启动的程序也可能继续运行。重试前请核对文件。
- **切换对话不会转移权限**。退出应用即失效，重启不会续跑本机命令。运行期间请保持应用开启。本机执行会暂停云端计算，关闭后恢复原设置。要让模型处理本机项目，请提供路径或更改起始目录，回形针选择的文件会上传到云端。

## 模型和数据

- **对话模型**固定为 `gpt-6.3-astra`，不自动降级。图片生成工具使用 `gpt-image-2.6-sunburst`。默认 Persistent 在服务端后台运行，期限 24 小时，设置 `store: true` 以便退出后取回。Low、Medium、High、XHigh 和 Max 通常使用流式响应和 `store: false`。使用远程 MCP 或本机执行时，各模式都会保存响应以便继续工具调用。
- **发送内容**包括本轮消息、选取的上下文、主动添加的附件、[内置编程偏好](src/guidance.aeth)和本机工具链检测结果。请求直达 OpenAI。编程偏好包括 AetherLang、模拟量子运行时和 [FileVeil](https://github.com/J-x-Z/fileveil)。只有手动开启本机完全访问后，模型才能在此 Mac 上执行命令。
- **远程 MCP** 由 OpenAI 连接。服务地址及可选的服务访问令牌会随请求发送给 OpenAI，用于连接并获取工具列表。请只连接可信服务，使用该服务专用的令牌。经你允许的调用参数会交给相应服务。附件选择、服务连接和待审批调用只在当前运行期间有效，服务令牌不写入本地聊天记录。
- **本机存储**位于 `~/Library/Application Support/Aether Chat/`。聊天记录以未加密的 JSON 保存在 `Threads/`，生成图保存在 `Generated/`。删除对话会清理对应的本地生成图，云端响应独立保留。更换临时签名的构建后，macOS 可能要求重新授权钥匙串。
- **外观**默认「深色 · 量子夜景」。菜单栏「外观」可选择「浅色 · 量子波浪」或跟随系统。右上角的 **6 Qubits** 可以暂停动画。两套背景均在本地模拟 6 个量子比特，浅色波浪还用到了 [64 点量子傅里叶变换](src/sky.aeth)，运行背景不产生 API 用量。

![浅色主题中的六量子比特波浪](docs/wave.png)

## 可选的 Codex 接入

先在应用中把密钥保存到钥匙串。若安装在「应用程序」，运行以下命令将本地 stdio 服务注册给 Codex。命令中不需要填写密钥。

```sh
codex mcp add aether_chat -- "/Applications/Aether Chat.app/Contents/MacOS/AetherChat" --mcp
```

在新的 Codex 会话中可以说「用 Aether Chat 复核这段算法，等任务完成后列出错误和用量」。只向可信的本地客户端开放此工具，复核会消耗 API 额度。

| 工具 | 用途 |
| --- | --- |
| `aether_environment` | 检查本机编译器。默认查询 GitHub 上的 AetherLang 稳定版本，传入 `check_updates: false` 可仅在本机检查。 |
| `astra_review` | 提交明确传入的文本，默认 Persistent。可选参数 `tools` 支持 `web_search`、`image_generation`、`code_interpreter`、`shell`，默认不附加这些工具。两种计算环境互斥。不会自行读取项目文件。 |
| `astra_status` | 凭同一个 `job_id` 查询进度、结果及用量。等待时请勿重复提交。 |
| `astra_cancel` | 取消指定后台请求。 |

桌面端授予的本机完全访问不会传给 Codex，`astra_review` 的 `shell` 始终在云端运行。MCP 的待处理任务恢复信息保存在 `~/Library/Application Support/Aether Chat/Codex/`，与桌面对话分开。要移除注册，运行 `codex mcp remove aether_chat`。

处理 Mac 上的 Linux 图形应用时，可以在聊天框的「技能」中选择 [Cocoa-Way](skills/cocoa-way/SKILL.md)，或在当条消息开头写 `$cocoa-way `。DMG 不会安装虚拟机、Cocoa-Way 或全局 Codex 技能。

## 从源码构建

在 Apple 芯片 Mac 上准备 Xcode Command Line Tools 和 [AetherLang 0.3.2](https://github.com/J-x-Z/AetherLang/releases/tag/v0.3.2)。离线测试还需要 Python 3。进入仓库根目录后执行以下命令。

```sh
aethc -V
./build.command --test
./build.command
open "build/Aether Chat.app"
```

离线测试使用模拟响应，无需 API 密钥。测试覆盖量子态归一化与傅里叶变换、流式解析、后台任务恢复、用量统计、附件和索引、图片清理、工具配置和 MCP。另在临时目录中实际编译并运行一个 AetherLang 程序，验证本机命令的结果回传、超时、停止和权限隔离。应用核心位于 [src](src)，macOS 外壳位于 [mac](mac)，本地 WebKit 界面位于 [ui](ui)。

## 许可

Aether Chat 采用 [MIT 许可证](LICENSE)。随应用编译的 AetherLang 标准库代码保留其 [Apache-2.0 许可证](licenses/AetherLang-Apache-2.0.txt)。
