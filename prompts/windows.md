# 给 Windows 上的 Codex

在 Windows 10 和 11 的 Intel / AMD x64 电脑上实现消息桥，功能对齐此仓库的 Mac 版。请直接完成代码、测试和本机打包，保留已有进度。使用当前仓库根目录，版本取 `VERSION`。如果环境缺工具，明确列出缺项并继续可完成的开发和离线验证。

## 1. 确认起点

- 先读 `README.md`、`docs/PORTING.md`、`docs/PROTOCOL.md`，对照 `engine/bridge.py`、`engine/tests/` 和 `clients/macos/{Sources,Tests,Art}/`。把移植清单逐条变成实现和测试。若有 Git，先检查工作区，保留用户修改。
- 检查系统版本、架构、.NET 10 SDK、Python、PyInstaller、Inno Setup。记录 Windows 10 的具体版本和运行时兼容实测结果。创建独立虚拟环境，安装 `engine/requirements.txt`，用该环境的解释器运行 `python -I -B scripts/test-engine.py`，保存基线。
- 离线使用 `config/Application.example.json`、模拟引擎和假控制器。不要查找真实密钥、访问个人会话、发送真实群消息或切换实际节点。

## 2. 开发并逐步验证

1. 在 `clients/windows/` 创建 C#、WPF、.NET 10 的 x64 工程和独立测试项目。先打通启动子进程、接收事件、停止退出。用模拟事件在无凭据时验证扫码到面板的全流程。生产模式缺应用凭据时显示配置提示。
2. 复用共享引擎，保留 `serve(reader)` 和 `control`。为 Windows 分支适配 [asyncio 信号与管道差异](https://docs.python.org/3.13/library/asyncio-platforms.html)，如用有界后台读线程向事件循环投递字节行和 EOF，确保退出不会阻塞。上报正确平台设备名称，保留 Mac 行为。WPF 用绝对路径、禁用 Shell、隐藏窗口、重定向标准流，异步读取且不记录原文。用 Job Object 等机制防止父进程崩溃留下监听。
3. 实现扫码、两步验证与小眼睛、Webhook 编辑与测试、范围确认、免打扰、特别关注、日志、统计、深浅色、暂停及注销。用当前用户的 DPAPI 保护会话、机器人地址和关注 ID，按 Windows 用户及应用账号隔离。提供托盘菜单、原生通知、登录自启和单实例。运行时在专用线程请求系统防休眠，允许关闭屏幕，停止时在同一线程释放。
4. 实现自动代理和 HTTP、SOCKS5 手填。按移植清单实现连接保护。Clash Verge Rev 只读取已有的 [external-controller-pipe](https://wiki.metacubex.one/config/general/)，限本机 `\\.\pipe\`，通过 [GetNamedPipeServerProcessId](https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-getnamedpipeserverprocessid) 等核验服务进程及可信安装来源，拒绝远程或身份不明的端点。其他代理保留普通重连。

## 3. 测试、打包与汇报

- 新增 `scripts/windows/` 下可重复执行的 PowerShell 测试与构建脚本。分别运行共享测试、`dotnet test`、打包后引擎的 `--self-test` 和 `--check-reminder-privacy`。检查事件分别为 `selftest` 和 `reminder_privacy`，均须 `ok=true`，后者 `policy=3`。再通过真实父子管道发送无效配置命令，断言收到预期错误事件。覆盖中文路径、分段读取、EOF、无控制台窗口、重复启动、进程崩溃、用户隔离、命名管道拒绝访问及手动换节点并发。
- 在 Windows 原生用 PyInstaller 构建带标准流的独立目录引擎，遵循[标准流说明](https://pyinstaller.org/en/stable/common-issues-and-pitfalls.html)，禁用 `--windowed` 与 `--noconsole`。发布自包含 `win-x64` 客户端，用 Inno Setup 将应用、引擎、证书依赖及图标一起打包到 `dist/windows/消息桥-Windows-<VERSION>-Setup.exe`。在无开发工具的测试机检查安装、升级、卸载、锁屏和休眠恢复，确认退出无残留子进程。
- 让 PowerShell 一条命令完成构建，无需先装 Make。接通根目录 `make windows`，只在原生环境且构建成功时返回成功。更新本平台 README、根 README、依赖锁定和测试报告，勿改其他平台构建。运行 `python -I -B scripts/check-repo.py`。汇报修改文件、复现命令、实际产物位置、校验值和未测项。不要提交本机构建产物或对外发布。
