# Flutter 桌面开发与打包

## 单一代码库

先克隆 [Flutter 分支](https://github.com/yinr77677-star/MessageBridge/tree/flutter-cross-platform)。已有仓库并且工作区干净时，在根目录运行下列命令，保留自己的工作分支。

```sh
git fetch origin --tags
git switch flutter-cross-platform
git pull --ff-only
```

本分支使用 Flutter 3.50.3、Dart 3.14.3，提交 `pubspec.lock`。从 [Flutter SDK 归档](https://docs.flutter.dev/install/archive) 选择对应版本，确保 `flutter --version` 和 `flutter doctor -v` 能识别本机桌面环境。移动端或浏览器的缺项不影响这三个目标。脚本从项目根目录执行，Python 依赖放在 `build/`，Flutter 依赖由 Pub 管理。

## 选择操作

在仓库根目录运行 `python3 scripts/flutter/desktop.py 操作名`。Windows 把 `python3` 换为 `py -3.13`，Ubuntu 用 `python3.13`。具体工具链见[每个平台的准备工作](#每个平台的准备工作)。

| 操作名 | 结果 | 需要发布者凭据 |
| --- | --- | --- |
| `test` | 静态分析和离线测试，含子进程通信 | 否 |
| `preview` | 只验证构建和安装，生成带 `-preview` 后缀的预览包，不能登录 | 否 |
| `run` | 编译并启动调试版，自动设置 `MB_PYTHON` 和 `MB_SCRIPT` | 是 |
| `build` | 将应用凭据编译进程序，生成目标平台的安装包 | 是 |

## 配置与分发

**终端用户无需任何应用配置文件。** 安装授权版后，首次使用时打开代理、扫码登录，按需输入两步验证密码，填写自己的机器人地址并确认范围。Flutter 和旧 Swift 版使用独立的应用标识与安全存储。已有 Swift 版用户应先退出正在监听的旧应用，避免重复提醒和同名覆盖。

### 仅在开发或打包电脑准备一次

将 [Application.example.json](../config/Application.example.json) 复制到仓库外。下列命令只在目标文件尚不存在时创建副本。之后用本地编辑器填写副本，保持仓库中的模板为空。

```sh
# macOS / Linux
(
  umask 077
  dir="$HOME/.config/messagebridge"
  mkdir -p "$dir"
  [ -e "$dir/Application.json" ] || cp config/Application.example.json "$dir/Application.json"
)
```

```powershell
# Windows PowerShell 7
$dir = Join-Path $HOME '.config\messagebridge'
New-Item -ItemType Directory -Path $dir -Force | Out-Null
$file = Join-Path $dir 'Application.json'
if (-not (Test-Path -LiteralPath $file)) {
    Copy-Item config/Application.example.json -Destination $file
}
```

使用 UTF-8 编码的普通 JSON 文件，大小不超过 1024 字节，不能使用符号链接。文件只含下列两个字段，每个字段只出现一次。使用有权用于本应用的凭据，调试时使用专用测试凭据。

| 字段 | 要求 |
| --- | --- |
| `api_id` | JSON 整数，范围为 1 至 2147483647，不加引号 |
| `api_hash` | JSON 字符串，32 个十六进制字符 |

如果已有私有 JSON，直接把 `MESSAGEBRIDGE_CONFIG` 设为仓库外的绝对路径。它只告诉构建脚本从哪里读取文件。下例仅对一次构建指定此路径。

```sh
# macOS。Linux 将 python3 改为 python3.13
MESSAGEBRIDGE_CONFIG="$HOME/Private/Application.json" python3 scripts/flutter/desktop.py build
```

```powershell
# Windows
$env:MESSAGEBRIDGE_CONFIG = (Resolve-Path "$HOME\Private\Application.json").Path
try {
    py -3.13 scripts/flutter/desktop.py build
} finally {
    Remove-Item Env:MESSAGEBRIDGE_CONFIG -ErrorAction SilentlyContinue
}
```

### 编译后如何生效

`run` 和 `build` 在编译时通过 Flutter 的 `--dart-define-from-file` 传入两个字段。[Dart 代码](../clients/flutter/lib/data/runtime.dart) 使用 `const int.fromEnvironment('api_id')` 和 `const String.fromEnvironment('api_hash')` 得到编译期常量。脚本在缺少凭据或格式无效时会停止，不会自动生成空白分发包。`preview` 不能与 `MESSAGEBRIDGE_CONFIG` 同时使用，运行前请先在当前终端取消这个变量。

安装包不包含原始 JSON。启动后，应用不读取外部 `Application.json`，也不从用户的系统环境变量获取凭据。更换凭据时结束当前调试会话并完整重新编译。已发出的版本需要重新打包，用户安装更新后才会生效。只改本地文件、重启旧包或热重载均无效。

**请限制分发范围。** 内置凭据可以从程序中提取。配置文件不可加入个人会话、手机号、Webhook、密码或联系人。私有 JSON、构建缓存、详细日志和带凭据的安装包不得上传到公开仓库或公开 CI。仅将最终安装包交给获授权的收件人，不要分享整个构建目录。参阅[隐私规范](../SECURITY.md)。

## 每个平台的准备工作

下列各组命令按需选择。在仓库根目录执行，`run` 会启动交互式调试，退出后再执行其他命令。只验证打包流程时，用 `preview` 替换 `build`，无需准备凭据或执行 `run`。

### macOS

使用 Apple Silicon、Rosetta、完整 Xcode（以 CI 使用的 macOS 15 镜像工具链为参考）、CocoaPods、命令行工具和带 pip 的 Python 3.10+。在 Xcode 中完成首次组件安装，确认 `xcodebuild -version` 能用。只有 Command Line Tools 的环境可执行本地分析与离线测试。完整打包要用 Xcode。参考 [Flutter macOS 配置](https://docs.flutter.dev/platform-integration/macos/setup)。

```sh
python3 scripts/flutter/desktop.py test
python3 scripts/flutter/desktop.py run
python3 scripts/flutter/desktop.py build
```

也可以用 `make test` 做离线测试，`make preview` 打预览包，`make run` 调试，`make build` 或 `make macos` 打授权版。Finder 能找到 flutter 命令时也可以双击「一键测试.command」「一键构建.command」。脚本借用旧版的 `make setup` 准备两套引擎环境。产物 `dist/flutter/macos/消息桥.app` 和 `消息桥-1.0.6-macOS.dmg` 应同时支持 arm64 与 x86_64。脚本校验原生程序、插件、框架、引擎的架构和签名。此版本仅为 ad hoc 签名。正式分发需另行签名、公证并验证。

### Windows 10 / 11 x64

安装 Git、Python 3.13 x64（含 py 启动器）、PowerShell 7、Visual Studio 的「使用 C++ 的桌面开发」工作负载（含 CMake、MSVC、Windows SDK 和 VC 可再分发文件）、Inno Setup 6.3+。确认可创建开发所需的符号链接。参考 [Flutter Windows 配置](https://docs.flutter.dev/platform-integration/windows/setup)。

```powershell
py -3.13 scripts/flutter/desktop.py test
py -3.13 scripts/flutter/desktop.py run
py -3.13 scripts/flutter/desktop.py build
```

产生 `dist/flutter/windows/消息桥-1.0.6-Windows-x64-Setup.exe`，安装在当前用户目录。设计目标为 Windows 10 和 11 的 Intel / AMD 64 位电脑。CI 构建机为 Windows Server，普通桌面安装、升级和卸载需另行验收。

### Linux x86_64

首测系统为 Ubuntu 24.04。准备 Python 3.13、对应的 venv 模块和以下系统依赖。安装包自检需要图形桌面。无显示器的构建机还需安装 `xvfb`、`xauth` 和 `dbus-x11`。在其他发行版上请先核对系统库和打包格式。

```sh
sudo apt-get update
sudo apt-get install -y git curl unzip xz-utils zip clang cmake ninja-build pkg-config libgtk-3-dev libsecret-1-dev libjsoncpp-dev libayatana-appindicator3-dev libnotify-dev liblzma-dev libstdc++-12-dev dpkg-dev
python3.13 scripts/flutter/desktop.py test
python3.13 scripts/flutter/desktop.py run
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

完整测试入口会另外设置 `MB_TEST_PYTHON` 并真实启动子进程，发送离线无效配置检查管道。

### 直接使用 flutter run

优先使用上面的 `desktop.py run`。需要从 IDE 或终端直接启动 Flutter 时，先完成本平台的 `desktop.py test`，准备依赖和解释器。调试版通过 `MB_PYTHON`、`MB_SCRIPT` 两个绝对路径启动本地引擎，发布版固定使用内置引擎。这两个环境变量不提供登录凭据。直接使用 Flutter 命令需要显式传入 `--dart-define-from-file`。这样会绕过脚本的输入校验，请先确认文件只包含上述两个字段。

从仓库根目录执行以下命令。若使用自定义路径，请把示例中的 JSON 路径替换为私有文件的绝对路径。

```sh
# Apple Silicon Mac
export MB_PYTHON="$PWD/build/macos/engine-build/build-arm64/bin/python"
export MB_SCRIPT="$PWD/engine/bridge.py"
cd clients/flutter
flutter run -d macos --debug --dart-define-from-file="$HOME/.config/messagebridge/Application.json"
```

```powershell
# Windows PowerShell 7
$env:MB_PYTHON = (Resolve-Path build/flutter/windows/venv/Scripts/python.exe).Path
$env:MB_SCRIPT = (Resolve-Path engine/bridge.py).Path
cd clients/flutter
flutter run -d windows --debug "--dart-define-from-file=$HOME\.config\messagebridge\Application.json"
```

```sh
# Ubuntu
export MB_PYTHON="$PWD/build/flutter/linux/venv/bin/python"
export MB_SCRIPT="$PWD/engine/bridge.py"
cd clients/flutter
flutter run -d linux --debug --dart-define-from-file="$HOME/.config/messagebridge/Application.json"
```

## 自动构建与验收

[工作流](../.github/workflows/flutter-desktop.yml)在此分支的代码推送时启动。每个平台独立运行，取消已被后续提交替代的同平台作业。查找对应提交下的 `messagebridge-平台-preview-提交号` 制品，默认保留 7 天。公开 CI 仅允许 `preview`，安装包名称带 `-preview`，例如 `消息桥-1.0.6-Windows-x64-Setup-preview.exe`。需要扫码时请使用发布者私下提供的授权包。准备正式发布时应先同步目标分支的触发规则、版本号与签名流程。

- 检查 Python 用例、Dart 分析、Flutter 测试、引擎自检、双模板隐私检查和实际通信。对最终可执行文件传入 `--check-credentials` 可离线检查编译结果。授权包应返回退出码 0，预览包应返回退出码 3。这项检查只能验证凭据是否内置且符合格式，无法证明服务器会接受它。
- 安装后在**专用测试账号、测试群及隔离代理环境**中验收登录、普通及星标、过滤、掉线告警、节点切换与回退，以及登录自启、防休眠、托盘和退出。详见[验收清单](PORTING.md)。
- 记录所测系统、架构、安装包摘要和提交号。编译通过和自动测试通过都不能替代真机体验测试。
- `make legacy-macos`、`make legacy-test` 和「生成朋友试用版.command」仍为原 Swift 1.0.6 流程。旧版打包文档中的 Make 目标可用 `make -f scripts/macos/legacy.mk 目标` 运行。
