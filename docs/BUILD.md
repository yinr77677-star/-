# 从干净源码构建消息桥

本页覆盖 macOS 1.0.6。Windows 与 Linux 在各自桌面系统开发，见[移植指南](PORTING.md)。首次构建只需源代码、工具链和网络，不需要旧 App、登录会话或 API 凭据。

## 1. 准备开发机

| 项目 | 要求和检查方法 |
| --- | --- |
| 硬件 | Apple Silicon Mac，在原生终端运行 `uname -m` 应为 `arm64`。脚本会实际执行两套二进制，需要 [Rosetta](https://support.apple.com/zh-cn/102527)。执行 `/usr/bin/arch -x86_64 /usr/bin/uname -m` 应打印 `x86_64`。 |
| Apple 工具链 | 安装 Xcode Command Line Tools 或完整 Xcode。缺失时运行 `xcode-select --install` 并等待安装结束。检查 `xcrun swiftc --version` 和 `xcrun --sdk macosx --show-sdk-version`。本次使用 Swift 5.10、SDK 14.4，App 最低目标 13.0。 |
| 引导 Python | 带 pip 的 Python 3.10+，可用 [Python 的 Mac 安装包](https://www.python.org/downloads/macos/)。检查 `python3 --version` 和 `python3 -I -m pip --version`。本次引导版本 3.10.6。 |
| 网络及目录 | 首次下载用到 PyPI、GitHub 发行文件和 codeload.github.com。使用可写的本机目录，保留数 GB 可用空间。不要在压缩包或只读磁盘映像内运行。 |

完整工程 ZIP 解压后进入 `MessageBridge`。需要 Git 历史可改用[本地 bundle 克隆](GIT.md#从-bundle-恢复)。在 Finder 中找到含 `Makefile` 的目录，在终端输入 `cd ` 后把这个文件夹拖进终端，回车。

## 2. 构建本机版

```sh
make doctor
make release
```

也可以双击根目录的「一键构建.command」。它会自动切到正确目录并执行 `make release`。若解压工具丢失执行权限，在确认来源后直接用上方命令即可。两种入口都不会安装、启动客户端、接入真实账号或修改系统休眠设置。

1. `make check` 检查源码文件，`make doctor` 检查构建环境、引擎版本和直接依赖。
2. `make setup` 在 `build/macos/` 安装 uv 0.14.0、两套 CPython 3.13.18 及各自的固定依赖。PyInstaller 6.22.3 在两端各自打包。dmgbuild 1.6.7 在独立的 arm64 环境中运行。
3. `make test` 在每个架构跑同一套 34 项 Python 用例、引擎自检和 Swift 测试。Swift 测试改用 `clients/macos/Tests/main.swift` 作入口。首次编译模块缓存时终端可能暂时没有新输出。
4. `make build` 从当前 `engine/bridge.py` 生成两个独立引擎，校验依赖、管道、隐私规则，合并两套 Swift 主程序。完成本地签名后分别用两种架构调用 `--check-engine`。
5. `make dmg` 校验签名、检查实际引擎、打包并核验镜像。`make guide` 用模板和 6 张示例图生成可离线阅读的 HTML。

每步也可以单独执行。`make build` 和 `make dmg` 自动准备工具，单独调用时跳过完整回归测试。`make macos` 与 `make release` 相同。重复执行会重新生成同名本机产物，旧产物需要保留时先在外部归档。不要在同一个工作区同时跑两次构建。

## 3. 找到产物

```text
dist/macos/
├── 消息桥.app              本机验证用，包含两套 Python 运行时
├── 消息桥-1.0.6.dmg        含本机版和 Applications 快捷方式
└── 消息桥-使用指南.html     可单独打开
```

```sh
app="$PWD/dist/macos/消息桥.app"
/usr/bin/lipo -archs "$app/Contents/MacOS/MessageBridge"
/usr/bin/codesign --verify --deep --strict "$app"
/usr/bin/hdiutil verify "$PWD/dist/macos/消息桥-1.0.6.dmg"
```

应看到 `arm64` 和 `x86_64`，后两条命令都要成功。详细核查见[测试说明](TESTING.md)。Rosetta 运行结果不能替代 Intel 真机验收。构建结果为 ad hoc 本地签名，给外部人员安装前阅读[发布说明](RELEASE.md)。

## 本机联调

只验证构建和离线逻辑可跳过本节。本机版从钥匙串加载开发者的应用凭据，新 Mac 缺少配置时会显示「等待应用配置」。如果该 Mac 已能正常登录，无需重复导入。**导入会更新当前用户本机版的应用凭据**，有现用版本时建议使用单独的 macOS 测试用户。

1. 将 [config/.env.example](../config/.env.example) 复制到仓库外的个人目录，例如 `$HOME/.messagebridge-dev.env`，设置为仅本人可读写。用本机编辑器填入自己获授权的 `TELEGRAM_API_ID` 和 `TELEGRAM_API_HASH`。不要把值粘贴到命令行或聊天中。
2. 仅在确认源码与产物可信时，执行以下命令。工具会检查本机构建签名，通过标准输入传入两个应用字段。

```sh
chmod 600 "$HOME/.messagebridge-dev.env"
python3 -I -B scripts/macos/load-local-api.py "$PWD/dist/macos/消息桥.app" "$HOME/.messagebridge-dev.env"
"$PWD/dist/macos/消息桥.app/Contents/MacOS/MessageBridge" --check-local-api
```

3. 若需真实联调，退出同一账号正在使用的旧监听程序以免重复提醒。打开新 App，使用测试账号和专用机器人。会话、Webhook 和特别关注名单通过应用界面管理。
4. [config/Application.example.json](../config/Application.example.json) 仅展示字段结构，故意留空，不能直接登录。朋友试用包另用 `make trial`，输入提示和分发限制见[发布说明](RELEASE.md)。

## 只测试共用引擎

在已准备好 Python 3.13 的环境中，使用隔离解释器。以下为 macOS / Linux 命令，Mac 完整构建已经包含这套测试，无需重复安装。

```sh
python3.13 -m venv .venv
.venv/bin/python -m pip install -r engine/requirements.txt
.venv/bin/python -I -B scripts/test-engine.py
```

Windows 开发时在 PowerShell 中用以下命令建立基线。桌面端和 Windows 进程管道适配仍需按[开发提示词](../prompts/windows.md)完成，任何失败都要记录。

```powershell
py -3.13 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r engine/requirements.txt
.\.venv\Scripts\python.exe -I -B scripts/test-engine.py
```

## 维护构建环境

- `make clean` 只删除本项目的 `build/macos/`，包括 Python、工具、缓存和中间文件，保留 `dist/`、源码、Git 和钥匙串。移动已构建目录后如遇解释器路径错误，执行 `make clean` 再 `make release`。切勿把个人文件存进构建目录。
- 更新 Python 依赖时，保持 [直接依赖](../engine/requirements.txt) 与 [Mac 全量清单](../scripts/macos/requirements-engine.txt) 版本一致。在干净目录重做双架构测试。制作 DMG 的依赖单独记录在[打包工具清单](../scripts/macos/requirements-dmg.txt)。
- 修改产品版本时同步更新 `VERSION`、引擎的 `app_version`、指南模板、文档与两个应用的构建号。版本号用于命名镜像、写入应用元数据和验证试用模板。固定依赖版本方便复现构建流程，编译器、签名与磁盘映像元数据仍可能使两次输出的摘要不同。
- 出错时先看终端第一条错误，对照[故障排查](TROUBLESHOOTING.md)。构建中断时，`dist/` 可能保留上一次成功生成的文件，不能只通过文件是否存在判断本次结果。
