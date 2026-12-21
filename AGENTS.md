# 在消息桥仓库继续开发

先读 [README](README.md)、[目录说明](docs/DIRECTORY.md) 和 [隐私规范](SECURITY.md)。在带 Git 的副本先查看 `git status --short --branch`，保留已有改动与两个 1.0.6 标签。解压得到的 ZIP 不含历史，也可以直接编辑。

- 按 [Flutter 开发指南](docs/FLUTTER.md) 运行 `scripts/flutter/desktop.py test` 和 `preview`。产物在 `dist/flutter/<平台>/`。仅在明确要求时更新已安装的应用。旧 Swift 构建使用 `make legacy-macos`。
- Windows 按 [Windows 任务](prompts/windows.md) 开发。Linux 按 [Linux 任务](prompts/linux.md) 开发。在目标平台执行实际构建，缺少的环境和未完成的验证要单列。
- 复用 `engine/bridge.py`、`engine/tests/` 与 [进程协议](docs/PROTOCOL.md)。三端共享 `clients/flutter/lib/`，原生适配放在该工程的桌面 runner，打包脚本放在 `scripts/flutter/`。修改共用协议时兼容现有 Mac 客户端，并补齐测试、协议和各端适配。
- 自动测试使用虚构账号和模拟网络。不要读取个人会话或密钥，不要切换正在使用的代理，不要向实际群发送消息。提醒仅限规定模板。预览构建与测试不依赖真实凭据。`run` 和 `build` 由开发者或发布者在私有环境运行，凭据只在编译时传入。
- 用安装了引擎依赖的解释器执行 `python -I -B scripts/test-engine.py`，提交前执行 `python -I -B scripts/check-repo.py`。有 Git 时另检查 `--staged` 和暂存差异。新增平台后同步更新 README、构建命令、目录表和测试说明，报告实际验证的系统与架构。
