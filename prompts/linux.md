# 在 Ubuntu 24.04 x86_64 上交给 Codex 的任务

打开完整的 MessageBridge 仓库，把以下任务交给 Codex。

请在 Ubuntu 24.04 x86_64 上继续开发和验收现有 Flutter 桌面版。先阅读 AGENTS.md、README.md、docs/FLUTTER.md、SECURITY.md 和 docs/PORTING.md。检查当前分支是否包含 flutter-cross-platform 的代码，保留本机改动、旧 Swift 客户端和两个基线标签。

1. 检查 flutter doctor -v 和当前系统构建工具。运行 `python3.13 scripts/flutter/desktop.py test`，记录原有问题。
2. 优先在 clients/flutter/lib 和 engine 中共用逻辑，只有系统特有代码才放入桌面适配层或 clients/flutter/linux。修复问题时补充离线测试。不要在本说明目录另建客户端。
3. 运行 `python3.13 scripts/flutter/desktop.py preview`，核对 dist/flutter/linux/ 下文件名带 `-preview` 的无凭据安装包。在获准的隔离测试机上验证安装、升级、启动、停止、退出及卸载。检查 Secret Service、D-Bus、GTK、桌面入口、无托盘回退、自启、锁屏与防休眠。明确记录 Wayland 或 X11、桌面环境和系统依赖。自动切换只允许使用受信任的现有本地套接字。
4. 对照 docs/PORTING.md 检查普通与星标固定请求、登录保护、免打扰、重连、切换和回退。没有明确联调许可时只使用虚构数据及模拟传输，禁止访问个人配置、真实群或修改在用代理。
5. 运行源码检查，报告提交、系统、架构、测试结果、安装包文件名与摘要，分开列出未验证项目和剩余风险。未经许可不要推送或发布。
