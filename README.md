# 消息桥 · MessageBridge

一个在个人电脑上运行的 Telegram 消息提醒工具。客户端在本机登录、监听和过滤消息，向指定的企业微信群机器人发出「🔔 你有一条新消息」或「⭐ 你有一条新消息」。星标表示特别关注。群里能看到提醒、时间和频率，收不到聊天正文、照片、文件或发件人姓名。连接状态和测试通知另用固定文案。

**当前版本 1.0.6。** 三端放在同一仓库，共用 Python 引擎。现在可以构建 macOS 客户端，另两端保留了开发入口。

| 平台 | 状态 | 从哪里开始 |
| --- | --- | --- |
| macOS 13+，Apple Silicon / Intel | 已有 Swift 源码、双架构测试和 DMG 构建脚本 | [自己构建](docs/BUILD.md) · [源代码](clients/macos/Sources/) |
| Windows 10 / 11 x64，Intel / AMD | 待实现 | [开发提示词](prompts/windows.md) · [预留目录](clients/windows/) |
| Linux 桌面，建议先测 Ubuntu 24.04 LTS x86_64 | 待实现 | [开发提示词](prompts/linux.md) · [预留目录](clients/linux/) |

## 在 Mac 上自己构建

准备一台 Apple Silicon Mac，安装 Rosetta、Xcode Command Line Tools 和带 pip 的 Python 3.10+。首次需要联网。[从 GitHub 拉取源码](docs/GIT.md#从-github-开始开发)或解压工程，进入含 `Makefile` 的 `MessageBridge` 文件夹。

**双击「一键构建.command」**，或在该目录运行以下两条命令。

```sh
make doctor
make release
```

终端显示「本机版构建成功」后，打开 `dist/macos/`，里面有 `消息桥.app`、`消息桥-1.0.6.dmg` 和 `消息桥-使用指南.html`。构建不会替换「应用程序」中的旧版，测试无需账号或机器人。

**本机包没有内置应用凭据。** 新电脑出现「等待应用配置」时，开发者按[本机联调](docs/BUILD.md#本机联调)导入自己的测试凭据。给朋友试用请按[发布指南](docs/RELEASE.md)另行打包。当前为本地签名，尚未做正式签名和公证。

| 我想做什么 | 命令 |
| --- | --- |
| 看所有命令 / 只安装依赖 | `make help` / `make setup` |
| 跑离线测试 | `make test` 或双击「一键测试.command」 |
| 单独构建 App / 连同 DMG 一起构建 | `make build` / `make dmg` |
| 检查源码中是否混入本机资料 | `make check` |

## 换到 Windows 或 Linux 接着做

安装 Git 后，在 Windows PowerShell 或 Linux 终端执行以下命令。末尾的 `MessageBridge` 指定本地目录名，避免使用只有一个短横线的仓库名。

```sh
git clone https://github.com/yinr77677-star/-.git MessageBridge
cd MessageBridge
```

已克隆过的项目请按 [Git 指南](docs/GIT.md#从-github-开始开发)同步。用 Codex 打开**整个 MessageBridge 目录**，按系统复制下面对应的一句话。

**Windows**

> 请阅读 AGENTS.md，执行 prompts/windows.md，在本机完成 Windows 客户端、测试及安装包，沿用已有进度并汇报实际通过和未验证的项目。

**Linux**

> 请阅读 AGENTS.md，执行 prompts/linux.md，在本机完成 Linux 客户端、测试及安装包，沿用已有进度并汇报实际通过和未验证的项目。

建议分别使用 `feature/windows`、`feature/linux` 分支，在各自系统编译。两端的 `make windows` 和 `make linux` 目前会提示开发入口并返回非零状态。开发者可按[功能验收单](docs/PORTING.md)逐项对照 Mac 版。

## 仓库导航

| 想了解的内容 | 入口 |
| --- | --- |
| 每个目录是什么，改功能要找哪个文件 | [完整目录说明](docs/DIRECTORY.md) · [架构](docs/ARCHITECTURE.md) |
| 消息过滤、提醒规则和客户端通信 | [共用引擎](engine/bridge.py) · [进程协议](docs/PROTOCOL.md) |
| 如何测试、定位问题和发布 | [测试](docs/TESTING.md) · [排障](docs/TROUBLESHOOTING.md) · [发布](docs/RELEASE.md) |
| 如何开分支、备份、恢复、保护隐私 | [协作](CONTRIBUTING.md) · [Git](docs/GIT.md) · [隐私](SECURITY.md) · [变更记录](CHANGELOG.md) |

Git 标签 `v1.0.6` 保存原始试用源码，`repo-1.0.6` 保存本次整理后的工程。后续开发从整理版开始。
