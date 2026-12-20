# 项目目录与文件职责

**改业务逻辑**先找 `engine/bridge.py`。**改 Mac 界面**先找 `clients/macos/Sources/`。**改打包流程**从 `Makefile` 进入 `scripts/macos/`。**补测试**分别放进 `engine/tests/` 和 `clients/macos/Tests/`。

## 全貌

```text
MessageBridge/
├── clients/
│   ├── macos/
│   │   ├── Sources/       正式客户端源码
│   │   ├── Tests/         独立 Swift 测试程序和离线界面预览
│   │   └── Art/           图标、DMG 背景及生成源码
│   ├── windows/           预留 Windows 客户端，只有开发说明
│   └── linux/             预留 Linux 客户端，只有开发说明
├── engine/
│   ├── bridge.py          共享 Python 引擎入口
│   ├── requirements.txt   跨平台直接依赖
│   └── tests/             离线单元与事件测试
├── scripts/
│   ├── check-repo.py      交接与提交前的源码检查
│   ├── test-engine.py     跨平台测试入口
│   └── macos/             Mac 环境准备、测试、构建、验证和发布
├── config/                无效占位配置
├── prompts/               交给目标系统上 Codex 的任务
├── docs/                  开发文档、用户指南模板和图片
├── build/macos/           本机中间目录，构建时生成
└── dist/macos/            本机产物，构建时生成
```

下表覆盖整理版中的全部文件。构建后自动出现的 `build/` 和 `dist/` 不在 Git 中。只有 Git 工作副本含隐藏的 `.git/` 版本数据库。

## 根目录

| 文件 | 职责 |
| --- | --- |
| [README.md](../README.md) · [AGENTS.md](../AGENTS.md) | 人员入门和 Codex 接手约定 |
| [VERSION](../VERSION) · [CHANGELOG.md](../CHANGELOG.md) | 产品版本和两次归档之间的变化 |
| [CONTRIBUTING.md](../CONTRIBUTING.md) · [SECURITY.md](../SECURITY.md) | 分支、提交、隐私和泄露处置 |
| [.gitignore](../.gitignore) · [.gitattributes](../.gitattributes) | 排除个人数据与构建产物，约定换行与二进制格式 |
| [Makefile](../Makefile) | 命令及执行顺序。运行 `make` 只显示帮助 |
| [一键构建.command](../一键构建.command) · [一键测试.command](../一键测试.command) | 双击分别执行 `make release`、`make test` |
| [生成朋友试用版.command](../生成朋友试用版.command) | 发布者专用。执行 `make trial`，需要在终端交互确认 |

## 共享引擎与测试

| 文件 | 职责 |
| --- | --- |
| [engine/bridge.py](../engine/bridge.py) | 解析逐行 JSON，扫码与两步验证、读取联系人、监听、过滤、星标匹配、Webhook、心跳、自检 |
| [engine/requirements.txt](../engine/requirements.txt) | 直接依赖。新平台要生成对应平台的完整打包清单 |
| [engine/tests/test_bridge.py](../engine/tests/test_bridge.py) | 模拟登录、提醒规则、投递结果、运行控制与恢复 |
| [engine/tests/test_reminder_events.py](../engine/tests/test_reminder_events.py) | 用 Telethon 事件验证发送者、群、频道和匿名消息 |
| [scripts/test-engine.py](../scripts/test-engine.py) | 自动发现以上用例，将结果转成进程退出码 |
| [scripts/check-repo.py](../scripts/check-repo.py) | 检查工作区、解压目录或 Git 暂存内容中的可疑文件与凭据模式 |

## Mac 源代码

下列文件均位于 [clients/macos/Sources](../clients/macos/Sources/)。使用 Swift 编译器直接构建，入口在 `main.swift`，无需寻找 Xcode 工程文件。

| Swift 文件 | 修改场景 |
| --- | --- |
| [main.swift](../clients/macos/Sources/main.swift) | App 生命周期、菜单栏、窗口、命令行自检 |
| [BridgeModel.swift](../clients/macos/Sources/BridgeModel.swift) | 主状态、登录阶段、启停、事件分派、账号隔离及界面数据 |
| [Onboarding.swift](../clients/macos/Sources/Onboarding.swift) | 登录引导、扫码、两步验证、首次配置 |
| [Dashboard.swift](../clients/macos/Sources/Dashboard.swift) | 主面板、统计、设置及运行日志入口 |
| [FavoritesView.swift](../clients/macos/Sources/FavoritesView.swift) | 特别关注列表、搜索、选择与保存 |
| [ProtectionView.swift](../clients/macos/Sources/ProtectionView.swift) | 连接保护设置及状态展示 |
| [Services.swift](../clients/macos/Sources/Services.swift) | 子进程与管道、钥匙串、代理、系统服务 |
| [ConnectionGuard.swift](../clients/macos/Sources/ConnectionGuard.swift) | 超时、断线计时、重连、切换计划、回退及取消 |
| [GuardAlerts.swift](../clients/macos/Sources/GuardAlerts.swift) | 本机通知和群运行状态提醒 |
| [Mihomo.swift](../clients/macos/Sources/Mihomo.swift) | 本机控制器识别、策略组、测速与节点选择 |
| [Journal.swift](../clients/macos/Sources/Journal.swift) | 脱敏日志模型、保存和展示 |

### Mac 测试与素材

| 文件 | 职责 |
| --- | --- |
| [Tests/main.swift](../clients/macos/Tests/main.swift) | 测试入口，替代正式入口。测试代理、密码、统计和日志，支持虚构数据截图 |
| [Tests/FavoriteDataTests.swift](../clients/macos/Tests/FavoriteDataTests.swift) | 特别关注及固定文案回归 |
| [Tests/GuardTests.swift](../clients/macos/Tests/GuardTests.swift) | 模拟断线、告警、恢复与回退 |
| [Tests/MihomoTests.swift](../clients/macos/Tests/MihomoTests.swift) | 模拟代理控制器、排序、切换和取消 |
| [Art/Generate.swift](../clients/macos/Art/Generate.swift) | 维护图标与安装背景的绘制代码。重新运行会写入素材目录 |
| [Art/AppIcon.icns](../clients/macos/Art/AppIcon.icns) · [Art/Installer.png](../clients/macos/Art/Installer.png) | 直接用于应用与 DMG，无需每次重新绘制 |

## Mac 构建与测试脚本

均位于 [scripts/macos](../scripts/macos/)。日常操作请走根目录 Make 目标，确保脚本以正确顺序运行。

| 文件 | 执行阶段 |
| --- | --- |
| [run.sh](../scripts/macos/run.sh) | 解析项目路径、环境检查、版本检查，分派各目标和清理 |
| [setup.sh](../scripts/macos/setup.sh) | 准备项目内 uv、两种 CPython、引擎环境和 DMG 环境 |
| [requirements-engine.txt](../scripts/macos/requirements-engine.txt) · [requirements-dmg.txt](../scripts/macos/requirements-dmg.txt) | 引擎及打包依赖的固定版本清单 |
| [test.sh](../scripts/macos/test.sh) | 逐架构跑 Python 测试、自检、编译和运行 Swift 测试 |
| [build-engine.sh](../scripts/macos/build-engine.sh) | 仅收集引擎入口和依赖，生成两个独立 PyInstaller 目录 |
| [verify-engine.py](../scripts/macos/verify-engine.py) | 核对架构、动态库、离线管道、隐私策略及实际自检结果 |
| [engine-notices.py](../scripts/macos/engine-notices.py) | 校验上游许可归档摘要，汇总 Python 和依赖的许可文本 |
| [build-app.sh](../scripts/macos/build-app.sh) | 编译和合并 Swift，组装应用、内置引擎及许可文件，本地签名 |
| [build-dmg.sh](../scripts/macos/build-dmg.sh) · [dmg-settings.py](../scripts/macos/dmg-settings.py) | 复核 App，排版 Finder 窗口，创建、检查并输出 DMG |
| [render-guide.py](../scripts/macos/render-guide.py) | 把指南图片内嵌到单个 HTML 文件 |
| [load-local-api.py](../scripts/macos/load-local-api.py) | 可选联调，将外部文件中的应用凭据传给本机版写入钥匙串 |
| [package-trial.py](../scripts/macos/package-trial.py) | 交互式配置试用副本，重签、验证并制作独立试用包 |

## 配置、平台与文档

| 文件 | 职责 |
| --- | --- |
| [config/.env.example](../config/.env.example) · [config/Application.example.json](../config/Application.example.json) | 本机导入示例与应用配置结构，均不含可用值 |
| [clients/windows/README.md](../clients/windows/README.md) · [prompts/windows.md](../prompts/windows.md) | Windows 开发入口及完整任务 |
| [clients/linux/README.md](../clients/linux/README.md) · [prompts/linux.md](../prompts/linux.md) | Linux 开发入口及完整任务 |
| [DIRECTORY.md](DIRECTORY.md) · [ARCHITECTURE.md](ARCHITECTURE.md) · [PROTOCOL.md](PROTOCOL.md) | 目录、运行原理和进程通信 |
| [BUILD.md](BUILD.md) · [TESTING.md](TESTING.md) · [TROUBLESHOOTING.md](TROUBLESHOOTING.md) | 从源码构建、自动与手工测试、定位错误 |
| [GIT.md](GIT.md) · [RELEASE.md](RELEASE.md) · [PORTING.md](PORTING.md) | 版本备份、发布检查、跨平台验收 |
| [guide.html](guide.html) | 用户指南模板。运行 `make guide` 后打开输出目录的 HTML |
| [images/](images/) | `icon.png` 图标、`favorites.png` 特别关注、`night.png` 深色界面、`panel.png` 面板、`protection.png` 连接保护、`history.png` 日志。只使用演示数据 |

## 构建产生的目录

- `build/macos/engine-build/` 保存工具、下载缓存、两套 Python、虚拟环境、打包中间文件和许可归档。`runtime/` 在 `build/macos/` 下保存经验证的引擎。
- `build/macos/dmg/` 保存镜像工具。`build/macos/swift/` 与 `build/macos/tests/` 保存编译缓存和测试可执行文件。
- `dist/macos/` 保存可交付产物。`make clean` 保留此目录。分享源码时用 [Git 导出方式](GIT.md)排除整个产物目录，尤其注意含应用凭据的试用包。
