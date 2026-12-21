# 消息桥 · MessageBridge

用自己的电脑监听 Telegram 新消息，在本机完成过滤和特别关注判断，通过 HTTPS Webhook 给企业微信群机器人发送提醒。普通消息显示「🔔 你有一条新消息」，特别关注显示「⭐ 你有一条新消息」。群成员可看到提醒时间、频率和星标，收不到原文、图片、文件、姓名、群名和账号 ID。

**Flutter 桌面版 1.0.6** 使用一套 Dart 界面和业务逻辑，复用本地 Python 引擎。各平台的原生工具链分别生成安装包。旧版 Swift 客户端保留在 [clients/macos](clients/macos/)，与 Flutter 使用独立的登录和设置。

**安装使用**　请选择发布者提供的授权安装包。应用已内置 Telegram 应用凭据，首次打开后扫码、填写自己的企业微信 Webhook、确认范围即可。无需填写 API ID 或 API Hash。文件名带 `-preview` 的公开构建仅供开发验证，无法登录。

![消息桥主面板，演示账号和模拟数据](docs/flutter/dashboard.png)

[扫码页面](docs/flutter/login.png) · [深色模式](docs/flutter/dark.png) · [构建说明](docs/FLUTTER.md) · [CI 记录](https://github.com/yinr77677-star/MessageBridge/actions/workflows/flutter-desktop.yml?query=branch%3Aflutter-cross-platform)

## 从 GitHub 开始

```sh
git clone --branch flutter-cross-platform https://github.com/yinr77677-star/MessageBridge.git
cd MessageBridge
```

在 Codex 打开整个 `MessageBridge` 目录。当前重构在 `flutter-cross-platform` 分支，原版标签 `v1.0.6`、`repo-1.0.6` 可用于回查。

## 启动和打包

**开发者或发布者只需在构建电脑上准备一次凭据。** 将 [模板](config/Application.example.json) 复制到仓库外的 `~/.config/messagebridge/Application.json`（Windows 为 `$HOME\.config\messagebridge\Application.json`），在副本中填入获授权的 `api_id` 和 `api_hash`。也可以把 `MESSAGEBRIDGE_CONFIG` 指向已有私有文件的绝对路径。详见[配置与分发](docs/FLUTTER.md#配置与分发)。

在仓库根目录运行相应命令。调试时把表中的 `build` 改成 `run`，只跑测试用 `test`，生成无凭据预览包用 `preview`。后两项无需应用凭据。

| 构建平台 | 生成可登录安装包 | 产物 |
| --- | --- | --- |
| Apple Silicon Mac，完整 Xcode、Rosetta | `python3 scripts/flutter/desktop.py build` | `dist/flutter/macos/` 下的通用 App 和 DMG |
| Windows x64，Visual Studio C++、Inno Setup、PowerShell 7 | `py -3.13 scripts/flutter/desktop.py build` | `dist/flutter/windows/` 下的 Setup.exe |
| Ubuntu 24.04 x86_64，GTK 及桌面开发库 | `python3.13 scripts/flutter/desktop.py build` | `dist/flutter/linux/` 下的 DEB |

三端均使用 Flutter 3.50.3。首次构建需要联网，安装包自带消息引擎与运行时，终端用户无需安装 Python 或 Flutter。编译完成后应用不读取 `Application.json`。更换凭据需要重新编译、打包并分发。内置凭据可从应用中提取，仅向获授权人员分发安装包。不要分享私有配置或整个构建目录。

## 使用顺序

1. 退出正在监听同一账号的旧版，避免收到两份提醒。打开电脑上的代理，按需指定 HTTP 或 SOCKS5 代理。
2. 使用 Telegram 扫码，有两步验证时输入密码。首次使用 Flutter 版需重新登录。
3. 填写自己的企业微信 Webhook，确认提醒范围后开启。点击「测试」会发送群里可见的固定测试消息。
4. 可设置特别关注、免打扰过滤、登录启动、防休眠和连接保护。自动切换共用节点与群异常提醒默认关闭。
5. 电脑需保持联网。关闭窗口后可从托盘重新打开，选择「停止提醒」会保留登录并释放防休眠。无可用托盘时从任务栏恢复窗口。

## 代码入口

| 目录 | 主要职责 |
| --- | --- |
| [clients/flutter/lib/](clients/flutter/lib/) | 三端共用界面、ViewModel、数据、桌面服务和连接保护 |
| [clients/flutter/test/](clients/flutter/test/) | 界面、状态、子进程协议、桌面服务、连接保护测试 |
| [engine/](engine/) | Telethon 登录、监听、隐私过滤、投递、心跳和本机代理控制 |
| [scripts/flutter/](scripts/flutter/) | 编译期凭据校验、原生构建、打包和自检 |
| [.github/workflows/flutter-desktop.yml](.github/workflows/flutter-desktop.yml) | 三套原生 runner，并行构建无凭据预览包 |

[完整目录](docs/DIRECTORY.md) · [架构与流程](docs/ARCHITECTURE.md) · [进程协议](docs/PROTOCOL.md) · [平台验收](docs/PORTING.md) · [隐私规范](SECURITY.md) · [Git 协作](docs/GIT.md) · [变更记录](CHANGELOG.md)
