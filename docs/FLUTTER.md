# Flutter 桌面开发与打包

## 单一代码库

先克隆 [Flutter 分支](https://github.com/yinr77677-star/MessageBridge/tree/feature/flutter-desktop)。已有仓库并且工作区干净时，在根目录运行下列命令，保留自己的工作分支。

```sh
git fetch origin --tags
git switch feature/flutter-desktop
git pull --ff-only
```

开发版本固定为 Flutter 3.50.3、Dart 3.14.3，提交 `pubspec.lock`。从 [Flutter SDK 归档](https://docs.flutter.dev/install/archive) 选择对应版本，确保 `flutter --version` 和 `flutter doctor -v` 能识别本机桌面环境。移动端或浏览器的缺项不影响这三个目标。脚本从项目根目录执行，Python 依赖放在 `build/`，Flutter 依赖由 Pub 管理。

## 每个平台的准备工作

### macOS

使用 Apple Silicon、Rosetta、完整 Xcode（以 CI 使用的 macOS 15 镜像工具链为参考）、CocoaPods、命令行工具和带 pip 的 Python 3.10+。在 Xcode 中完成首次组件安装，确认 `xcodebuild -version` 能用。只有 Command Line Tools 的环境可执行本地分析与离线测试。完整打包要用 Xcode。参考 [Flutter macOS 配置](https://docs.flutter.dev/platform-integration/macos/setup)。

```sh
python3 scripts/flutter/desktop.py test
python3 scripts/flutter/desktop.py build
```

也可以运行 `make test`、`make macos`。Finder 能找到 flutter 命令时也可以双击「一键测试.command」「一键构建.command」。脚本借用旧版的 `make setup` 准备两套引擎环境。产物 `dist/flutter/macos/消息桥.app` 和 `消息桥-1.0.6-macOS.dmg` 应同时支持 arm64 与 x86_64。脚本校验原生程序、插件、框架、引擎的架构和签名。此版本仅为 ad hoc 签名。正式分发需另行签名、公证并验证。

### Windows 10 / 11 x64

安装 Git、Python 3.13 x64（含 py 启动器）、PowerShell 7、Visual Studio 的「使用 C++ 的桌面开发」工作负载（含 CMake、MSVC、Windows SDK 和 VC 可再分发文件）、Inno Setup 6.3+。确认可创建开发所需的符号链接。参考 [Flutter Windows 配置](https://docs.flutter.dev/platform-integration/windows/setup)。

```powershell
py -3.13 scripts/flutter/desktop.py test
py -3.13 scripts/flutter/desktop.py build
```

产生 `dist/flutter/windows/消息桥-1.0.6-Windows-x64-Setup.exe`，安装在当前用户目录。设计目标为 Windows 10 和 11 的 Intel / AMD 64 位电脑。CI 构建机为 Windows Server，普通桌面安装、升级和卸载需另行验收。

### Linux x86_64

首测系统为 Ubuntu 24.04。准备 Python 3.13、对应的 venv 模块和以下系统依赖。在其他发行版上请先核对系统库和打包格式。

```sh
sudo apt-get update
sudo apt-get install -y git curl unzip xz-utils zip clang cmake ninja-build pkg-config libgtk-3-dev libsecret-1-dev libjsoncpp-dev libayatana-appindicator3-dev libnotify-dev liblzma-dev libstdc++-12-dev dpkg-dev
python3.13 scripts/flutter/desktop.py test
python3.13 scripts/flutter/desktop.py build
```

产生 `dist/flutter/linux/消息桥-1.0.6-linux-amd64.deb`。运行端需要 Secret Service、D-Bus 会话和相应桌面服务。没有密钥环时不能保存个人会话。托盘不可用时最小化窗口。门户不支持防休眠时检查日志及桌面电源设置。参考 [Flutter Linux 配置](https://docs.flutter.dev/platform-integration/linux/setup)。

## 日常开发

先完成所在平台的 `test` 命令。仅修改界面时，进入 `clients/flutter` 执行下列命令。测试使用模拟账号和控制器，绝不向真实群发信。

```sh
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed lib test
flutter analyze --no-pub
flutter test --no-pub --reporter expanded
```

完整测试入口会另外设置 `MB_TEST_PYTHON` 并真实启动子进程，发送离线无效配置检查管道。要用 `flutter run` 联调，引擎需由两个**绝对路径**指定。把 `MB_PYTHON` 设为项目引擎解释器，将 `MB_SCRIPT` 设为仓库中的 `engine/bridge.py`。只有调试构建读取这两个变量。发布构建固定使用随包引擎。示例在根目录执行。

```sh
export MB_PYTHON="$PWD/build/macos/engine-build/build-arm64/bin/python"
export MB_SCRIPT="$PWD/engine/bridge.py"
cd clients/flutter
flutter run -d macos
```

Linux 的解释器为 `build/flutter/linux/venv/bin/python`，目标 `-d linux`。Windows PowerShell 可使用以下命令。

```powershell
$env:MB_PYTHON=(Resolve-Path build/flutter/windows/venv/Scripts/python.exe).Path
$env:MB_SCRIPT=(Resolve-Path engine/bridge.py).Path
cd clients/flutter
flutter run -d windows
```

## 配置与分发

仓库和公开 Actions 构建只含空模板。在独立测试账号下，把 [Application.example.json](../config/Application.example.json) 复制到仓库外，文件名改为 `Application.json`，使用本地编辑器填写已获授权的应用 ID 和 Hash。文件只允许两个字段。应用凭据与个人登录会话分开管理。禁止加入自己的手机号、二维码、Webhook、联系人或个人会话。

- **只在本机联调**　将文件放进该应用的 `getApplicationSupportDirectory()`。下表列出常用路径。限制文件访问权。重新打开或点击「重新检查」。应用优先读取包内配置。系统安全存储保护会话、机器人地址和星标 ID。
- **本机生成授权试用版**　发布者将环境变量 `MESSAGEBRIDGE_CONFIG` 设为仓库外授权 JSON 的绝对路径，再运行本平台的构建入口。仅打包时复制配置。收件人可以提取应用凭据，需提前确认分发权限。GitHub Actions 和其他 CI 禁止使用该变量。不要提交此文件或把配置放进工作流。
- **安装时注意**　Flutter 版与 Swift 版应用 ID、密钥存储分开。请先退出正在监听的旧版，备份旧应用，避免重名替换。首次使用 Flutter 版需重新扫码、填写机器人并设定星标。预览包未经开发者正式签名，不建议广泛分发。

### 本地应用配置位置

以下路径供开发者在未注入配置的安装包上联调用。先启动一次客户端，再核对实际生成的支持目录，避免把文件放入 Flutter 工程或程序签名目录。

| 平台 | 当前用户的默认配置文件 |
| --- | --- |
| macOS 13+ | `~/Library/Application Support/app.messagebridge.desktop/Application.json` |
| Windows | `%APPDATA%\app.messagebridge\MessageBridge\Application.json` |
| Linux | `~/.local/share/app.messagebridge.desktop/Application.json`，如指定 `$XDG_DATA_HOME` 则用它替换 `~/.local/share`。旧目录或未识别应用 ID 时可能使用 `message_bridge` |

### 本机打包时提供授权应用配置

公开构建直接运行上面的命令，不设置此变量。私有构建仅使用获得分发授权的应用配置，文件须在仓库外，大小不超过 1024 字节。使用临时环境变量避免影响下一次普通构建。

```sh
# macOS。Linux 将 python3 改为 python3.13
MESSAGEBRIDGE_CONFIG="$HOME/Private/Application.json" python3 scripts/flutter/desktop.py build
```

```powershell
# Windows PowerShell 7
$env:MESSAGEBRIDGE_CONFIG = (Resolve-Path "$HOME\Private\Application.json").Path
try {
    py -3.13 scripts/flutter/desktop.py build
} finally {
    Remove-Item Env:MESSAGEBRIDGE_CONFIG -ErrorAction SilentlyContinue
}
```

同一目录多次构建会替换同名产物。请把已配置的私有安装包单独保管，避免与未配置的自行编译版混用。

## 自动构建与验收

[工作流](../.github/workflows/flutter-desktop.yml)在此分支的代码推送时启动。每个平台独立运行，取消已被后续提交替代的同平台作业。查找对应提交下的 `messagebridge-平台-提交号` 制品，默认保留 7 天。仅上传无凭据的安装文件。准备正式发布时应先同步目标分支的触发规则、版本号与签名流程。

- 检查 Python 用例、Dart 分析、Flutter 测试、引擎自检、双模板隐私检查和实际通信。
- 安装后在**专用测试账号、测试群及隔离代理环境**中验收登录、普通及星标、过滤、掉线告警、节点切换与回退，以及登录自启、防休眠、托盘和退出。详见[验收清单](PORTING.md)。
- 记录所测系统、架构、安装包摘要和提交号。编译通过和自动测试通过都不能替代真机体验测试。
- `make legacy-macos`、`make legacy-test` 和「生成朋友试用版.command」仍为原 Swift 1.0.6 流程。旧版打包文档中的 Make 目标可用 `make -f scripts/macos/legacy.mk 目标` 运行。
