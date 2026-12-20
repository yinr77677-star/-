# 给 Linux 上的 Codex

请在当前仓库实现消息桥 Linux 桌面客户端，直接写代码、测试和打包。首个建议验收环境为 Ubuntu 24.04 LTS x86_64 桌面，优先 Wayland，兼测 X11。版本取 `VERSION`。记录实际发行版、架构和桌面会话。若只有无图形界面的构建机，继续构建和离线测试，并列出待桌面验证项。

## 1. 确认起点

- 阅读 `README.md`、`docs/PORTING.md`、`docs/PROTOCOL.md`，核对 `engine/bridge.py`、`engine/tests/`、`clients/macos/{Sources,Tests,Art}/`。按移植清单逐条实现并测试，保留已有进度和用户改动。
- 检查 C++、CMake、Qt 6、Python、PyInstaller、D-Bus、libsecret 和 Debian 打包工具。创建独立虚拟环境，安装 `engine/requirements.txt`，用该环境执行 `python -I -B scripts/test-engine.py`，记录基线。
- 用 `config/Application.example.json` 和模拟数据完成离线开发。不要访问个人密钥、真实会话、实际企业微信群或用户正在使用的代理控制器。

## 2. 实现桌面与引擎

1. 在 `clients/linux/` 用 C++、Qt 6 Widgets、Qt DBus、CMake 创建工程与 Qt Test 测试。用 QProcess 按绝对路径启动共享引擎，异步解析有界 JSON 行，处理 EOF、取消、崩溃和父进程退出。按平台修正引擎设备名称，保留 Mac 和其他平台行为。先用模拟事件贯通界面，再验证打包引擎的真实管道。
2. 对齐中文深浅色、扫码与两步验证密码显示、Webhook 编辑和测试、范围确认、免打扰、特别关注、统计、日志、暂停与注销。缺应用凭据要能打开并解释原因。用 libsecret 接入 [Secret Service](https://specifications.freedesktop.org/secret-service/latest/)，隔离系统用户和账号，索引标签不放姓名或真实账号。服务缺失、锁定或拒绝访问时明确提示，允许重试或用户选择仅本次使用，禁止明文落盘、覆盖旧资料和静默启用自动登录。
3. 实现托盘、桌面通知、单实例唤回及 [XDG 登录自启](https://specifications.freedesktop.org/autostart/latest/)。无托盘时提供可靠的重新打开窗口和退出入口，无法唤回时保持窗口可见。运行期间通过 [Inhibit 门户](https://flatpak.github.io/xdg-desktop-portal/docs/doc-org.freedesktop.portal.Inhibit.html) 请求 Suspend（4），不请求 Idle（8）。停止或退出释放请求，桌面不支持或拒绝时明确提示。验证熄屏、锁屏、系统唤醒后重连。
4. 支持系统代理识别及 HTTP、SOCKS5 手填。按移植清单实现连接保护。仅对已有 [Mihomo external-controller-unix](https://wiki.metacubex.one/config/general/) 套接字提供切换。核验路径、目录权限、套接字属主及对端凭据，拒绝不明服务。缺失或无权限时保留普通重连，禁止自动提权、重写配置或新增 TCP 端口。

## 3. 原生构建与验收

- 在 `scripts/linux/` 提供可重复执行的构建和测试脚本。运行共享测试、CTest、打包后引擎的 `--self-test` 和 `--check-reminder-privacy`，要求 `selftest` 和 `reminder_privacy` 事件均 `ok=true`，后者 `policy=3`。用无效配置在实际管道验证错误事件、中文路径、EOF 和退出。覆盖无托盘、无通知权限、密钥环不可用、套接字失效、手动换节点及进程被终止。
- 在目标 Linux 构建 PyInstaller 独立目录引擎和 Qt 客户端，用 Debian 工具生成 `dist/linux/messagebridge_<VERSION>_amd64.deb`，包含桌面入口、图标、引擎及证书依赖，声明 Qt、Wayland 插件等运行库依赖。以普通用户运行客户端。在干净 Ubuntu 桌面测试安装、升级、卸载、自启、锁屏和唤回，不依赖开发环境，无残留监听。
- 接通根目录 `make linux`，原生构建失败应返回非零。更新本平台 README、根 README、依赖锁定和测试报告，勿改其他平台构建。运行 `python -I -B scripts/check-repo.py`。汇报所改文件、复现命令、实际产物路径、校验值、实测与待测环境。不要提交本机产物或对外发布。
