# 项目目录与文件职责

**改界面**从 `clients/flutter/lib/ui/` 开始。**改业务流程**看 `lib/application/`。**改消息过滤和投递**看 `engine/bridge.py`。**改构建**从 `scripts/flutter/desktop.py` 开始。原 Swift 客户端单独保留用于回归和兼容。

## 全貌

```text
MessageBridge/
├── .github/workflows/    三端 CI
├── clients/
│   ├── flutter/           三端共用的 Flutter 工程
│   │   ├── lib/           Dart 源码
│   │   ├── test/          单元、组件与离线集成测试
│   │   ├── assets/        应用图标与托盘资源
│   │   └── macos/ windows/ linux/   平台宿主、系统配置与原生桥接
│   ├── macos/
│   │   ├── Sources/       旧版 Swift 客户端源码
│   │   ├── Tests/         独立 Swift 测试程序和离线界面预览
│   │   └── Art/           图标、DMG 背景及生成源码
│   ├── windows/           Windows 开发说明，工程在 flutter/windows/
│   └── linux/             Linux 开发说明，工程在 flutter/linux/
├── engine/
│   ├── bridge.py          共享 Python 引擎入口
│   ├── proxy_control.py  独立的本机 Mihomo 控制适配
│   ├── requirements.txt   跨平台直接依赖
│   └── tests/             离线单元与事件测试
├── scripts/
│   ├── flutter/           统一入口、引擎打包和三端安装器
│   ├── check-repo.py      交接与提交前的源码检查
│   ├── test-engine.py     跨平台测试入口
│   └── macos/             Mac 环境准备、测试、构建、验证和发布
├── config/                无效占位配置
├── prompts/               交给目标系统上 Codex 的任务
├── docs/                  开发文档、用户指南模板和图片
├── build/                 本机中间目录，构建时生成
└── dist/                  新产物在 flutter/，原 Swift 产物在 macos/
```

下表按功能列出维护入口。构建后自动出现的 `build/` 和 `dist/` 不在 Git 中。只有 Git 工作副本含隐藏的 `.git/` 版本数据库。

## 根目录

| 文件 | 职责 |
| --- | --- |
| [README.md](../README.md) · [AGENTS.md](../AGENTS.md) | 人员入门和 Codex 接手约定 |
| [VERSION](../VERSION) · [CHANGELOG.md](../CHANGELOG.md) | 产品版本和两次归档之间的变化 |
| [CONTRIBUTING.md](../CONTRIBUTING.md) · [SECURITY.md](../SECURITY.md) | 分支、提交、隐私和泄露处置 |
| [.gitignore](../.gitignore) · [.gitattributes](../.gitattributes) | 排除个人数据与构建产物，约定换行与二进制格式 |
| [Makefile](../Makefile) | 命令及执行顺序。运行 `make` 只显示帮助 |
| [一键构建.command](../一键构建.command) · [一键测试.command](../一键测试.command) | 双击分别执行 `make release`、`make test` |
| [生成朋友试用版.command](../生成朋友试用版.command) | 原 Swift 版发布者专用。执行 `make trial`，需要在终端交互确认 |

## Flutter 客户端和安装包

以下 Dart 路径相对于 [clients/flutter/lib](../clients/flutter/lib/)。原生宿主和 Flutter 资源位于 [clients/flutter](../clients/flutter/)。

| 位置 | 维护内容 |
| --- | --- |
| `main.dart` | 构造并注入依赖、首个窗口、托盘回调、退出流程、`--check-credentials` 和 `--check-engine` 自检 |
| `domain/models.dart` | 阶段、状态、代理、保护选项、联系人、日志记录，使用纯 Dart 类型 |
| `application/contract.dart`、`bridge_view_model.dart` | 页面读写接口、数据绑定、设置、初始化和关闭 |
| `application/account.dart`、`monitor.dart`、`channel.dart` | 登录与注销、特别关注、监听生命周期、统计、串行操作及进程替换 |
| `data/runtime.dart`、`engine.dart`、`contacts.dart`、`repository.dart` | 校验编译期凭据、定位内置引擎、读写 JSON 行、分页组装和保存设置 |
| `guard/connection_guard.dart`、`guard_alerts.dart`、`mihomo_controller.dart` | 心跳和退避、告警去重、离线恢复、候选测速与回退 |
| `desktop/desktop.dart`、`native.dart`、`power.dart`、`proxy.dart`、`single_instance.dart`、`storage.dart` | 窗口、托盘、通知、登录自启、防休眠、系统代理、单实例和本地存储 |
| `ui/bridge_app.dart`、`onboarding.dart`、`dashboard.dart` | 中文主题、扫码、机器人设置、范围确认和主面板 |
| `ui/contacts.dart`、`journal.dart`、`settings.dart`、`common.dart`、`secret_field.dart`、`bridge_scene.dart` | 联系人选择、日志、各项设置、共用控件、密码显隐和装饰插画 |
| [pubspec.yaml](../clients/flutter/pubspec.yaml)、`pubspec.lock`、`analysis_options.yaml` | 包名、资源、依赖范围、锁定版本和静态分析规则 |
| [test](../clients/flutter/test/) | 按 application、data、desktop、guard、ui 分组。`ui/preview.dart` 用演示数据渲染图片 |
| [macos](../clients/flutter/macos/)、[windows](../clients/flutter/windows/)、[linux](../clients/flutter/linux/) | Xcode、Visual Studio/CMake、GTK/CMake 宿主和系统图标 |
| [desktop.py](../scripts/flutter/desktop.py) | 按 `test`、`preview`、`run`、`build` 准备环境，执行测试或调用对应平台脚本 |
| [test_compile_app.py](../scripts/flutter/test_compile_app.py) | 用虚构数据验证编译期凭据校验和预览模式隔离 |
| [macos.sh](../scripts/flutter/macos.sh) | 组合双架构 Flutter、两套 Python 运行时、临时签名和 DMG |
| [windows.ps1](../scripts/flutter/windows.ps1) · [setup.iss](../scripts/flutter/setup.iss) | x64 应用、运行库与 Inno Setup 安装器 |
| [linux.sh](../scripts/flutter/linux.sh) | Ubuntu amd64 应用、桌面入口与 DEB |
| [compile_app.py](../scripts/flutter/compile_app.py) | 三端共用的编译入口，校验私有配置并在编译时传入 Dart 常量 |
| [package_engine.py](../scripts/flutter/package_engine.py)、[requirements.txt](../scripts/flutter/requirements.txt) | Windows/Linux 引擎和固定依赖 |
| [flutter-desktop.yml](../.github/workflows/flutter-desktop.yml) | 原生构建矩阵、锁定依赖、自动化测试和无凭据的 `-preview` 制品 |
| [legacy.mk](../scripts/macos/legacy.mk) | 原 Swift 构建和测试，Flutter 在 Mac 复用其中的引擎准备步骤 |

## 共享引擎与测试

| 文件 | 职责 |
| --- | --- |
| [engine/bridge.py](../engine/bridge.py) | 解析逐行 JSON，扫码与两步验证、读取联系人、监听、过滤、星标匹配、Webhook、心跳、自检 |
| [engine/requirements.txt](../engine/requirements.txt) | 用于运行共享引擎的直接依赖 |
| [engine/tests/test_bridge.py](../engine/tests/test_bridge.py) | 模拟登录、提醒规则、投递结果、运行控制与恢复 |
| [engine/tests/test_reminder_events.py](../engine/tests/test_reminder_events.py) | 用 Telethon 事件验证发送者、群、频道和匿名消息 |
| [scripts/test-engine.py](../scripts/test-engine.py) | 自动发现以上用例，将结果转成进程退出码 |
| [scripts/check-repo.py](../scripts/check-repo.py) | 检查工作区、解压目录或 Git 暂存内容中的可疑文件与凭据模式 |

## 原 Swift 客户端源码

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

## 原 Swift 构建与共用 Mac 引擎脚本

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

- `clients/flutter/.dart_tool/` 和 `clients/flutter/build/` 是 Flutter 工具生成的依赖元数据与中间产物。私有构建后可能含应用凭据，不要对外分享。
- `build/flutter/` 保存 Windows 和 Linux 的开发环境与打包临时目录。`dist/flutter/<平台>/` 存放该系统的最终安装包。见 [Flutter 开发指南](FLUTTER.md)。
- `build/macos/engine-build/` 保存工具、下载缓存、两套 Python、虚拟环境、打包中间文件和许可归档。`runtime/` 在 `build/macos/` 下保存经验证的引擎。
- `build/macos/dmg/` 保存镜像工具。`build/macos/swift/` 与 `build/macos/tests/` 保存编译缓存和测试可执行文件。
- `dist/macos/` 保存可交付产物。`make clean` 保留此目录。分享源码时用 [Git 导出方式](GIT.md)排除整个产物目录，尤其注意含应用凭据的试用包。
