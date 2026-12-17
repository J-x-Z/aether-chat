# Aether Chat

一款用 [AetherLang](https://github.com/J-x-Z/AetherLang) 编写的 macOS 客户端。适合把代码、推导或实验结果交给 GPT-6.3 Astra 做一次独立复核。

**[下载 Aether Chat 1.2.0 · Apple 芯片版 DMG](https://github.com/J-x-Z/aether-chat/releases/download/v1.2.0/Aether-Chat-1.2.0-macOS-arm64.dmg)**　·　[校验值与发行说明](https://github.com/J-x-Z/aether-chat/releases/tag/v1.2.0)　·　[Fallenstar.Studio](https://fallenstar.studio/)

需要 Apple 芯片、macOS 14 或更高版本，以及你自己的 OpenAI API 密钥和对应模型权限。界面为简体中文。此独立项目使用本地临时签名，尚未通过 Apple 公证，首次启动可能受到 macOS 限制。

![Aether Chat 默认深色主题下的新对话窗口](docs/night.png)

## 安装和使用

1. 下载 DMG，打开后把 Aether Chat 拖进「应用程序」。不需要安装 AetherLang 或 Codex。
2. 从「应用程序」启动。若系统无法验证开发者，请先核对下载来源与下方校验值，再阅读 [Apple 的打开说明](https://support.apple.com/zh-cn/102445)。仅在信任此版本时为该应用单独放行。
3. 点击右上角「设置 API 密钥」或按 `⌘,`。在系统安全输入框中粘贴密钥。勾选保存到这台 Mac 的钥匙串，或取消勾选以仅在本次运行时使用。请勿将密钥贴进聊天框。
4. 选择「复核代码」「检查论证」或「验算结果」，填入材料后发送。点击回复旁的 token 数可查看输入、输出、缓存、推理用量，以及提交时的速率余量。赠送额度余额另见侧栏。

下载后用终端计算 SHA-256，与[本版的 SHA256SUMS](https://github.com/J-x-Z/aether-chat/releases/download/v1.2.0/SHA256SUMS) 比较。

```sh
shasum -a 256 "$HOME/Downloads/Aether-Chat-1.2.0-macOS-arm64.dmg"
```

### 模型和数据

- **仅请求 `gpt-6.3-astra`**，没有自动降级。不同项目的可用模式可能不同。默认 Persistent 使用服务端后台响应，设置 `store: true` 和 24 小时任务期限，退出后可以继续查询。Low、Medium、High、XHigh 和 Max 使用流式响应并设置 `store: false`。实际调用使用你自己的 API 额度。
- **发送内容**包括本轮消息、选取的对话上下文、[内置编程偏好](src/guidance.aeth)和本机工具链检测结果。请求直达 OpenAI。编程偏好涉及 AetherLang、模拟量子运行时和 [FileVeil](https://github.com/J-x-Z/fileveil)。聊天客户端不会根据模型回复执行安装命令。
- **本机存储**将聊天记录以未加密的 JSON 文件保存在 `~/Library/Application Support/Aether Chat/Threads/`。请勿把这个目录作为问题附件。删除本地历史不会删除已交给服务端保存的响应。更换临时签名的构建后，macOS 可能要求重新授权钥匙串。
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
| `astra_review` | 提交明确传入的文本，默认 Persistent。工具不会自行读取项目文件。 |
| `astra_status` | 凭同一个 `job_id` 查询进度、结果及用量。等待时请勿重复提交。 |
| `astra_cancel` | 取消指定后台请求。 |

MCP 的待处理任务恢复信息保存在 `~/Library/Application Support/Aether Chat/Codex/`，与桌面对话分开。要移除注册，运行 `codex mcp remove aether_chat`。

处理 Mac 上的 Linux 图形应用时，可以在聊天框的「技能」中选择 [Cocoa-Way](skills/cocoa-way/SKILL.md)，或在当条消息开头写 `$cocoa-way `。DMG 不会安装虚拟机、Cocoa-Way 或全局 Codex 技能。

## 从源码构建

在 Apple 芯片 Mac 上准备 Xcode Command Line Tools 和 [AetherLang 0.3.1](https://github.com/J-x-Z/AetherLang/releases/tag/v0.3.1)。离线测试还需要 Python 3。进入仓库根目录后执行以下命令。

```sh
aethc -V
./build.command --test
./build.command
open "build/Aether Chat.app"
```

离线测试使用模拟响应，无需 API 密钥。测试覆盖量子态归一化与傅里叶变换、流式解析、后台任务恢复、用量统计和 MCP。应用核心位于 [src](src)，macOS 外壳位于 [mac](mac)，本地 WebKit 界面位于 [ui](ui)。

## 许可

Aether Chat 采用 [MIT 许可证](LICENSE)。随应用编译的 AetherLang 标准库代码保留其 [Apache-2.0 许可证](licenses/AetherLang-Apache-2.0.txt)。
