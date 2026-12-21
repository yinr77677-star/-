# 在 Windows 10 / 11 x64 上交给 Codex 的任务

打开完整的 MessageBridge 仓库，把以下任务交给 Codex。

请在 Windows 10 / 11 x64 上继续开发和验收现有 Flutter 桌面版。先阅读 AGENTS.md、README.md、docs/FLUTTER.md、SECURITY.md 和 docs/PORTING.md。检查当前分支是否包含 flutter-cross-platform 的代码，保留本机改动、旧 Swift 客户端和两个基线标签。

1. 检查 flutter doctor -v 和当前系统构建工具。运行 `py -3.13 scripts/flutter/desktop.py test`，记录原有问题。
2. 优先在 clients/flutter/lib 和 engine 中共用逻辑，只有系统特有代码才放入桌面适配层或 clients/flutter/windows。修复问题时补充离线测试。不要在本说明目录另建客户端。
3. 运行 `py -3.13 scripts/flutter/desktop.py preview`，核对 dist/flutter/windows/ 下文件名带 `-preview` 的无凭据安装包。在获准的隔离测试机上验证安装、升级、启动、停止、退出及卸载。检查托盘、通知、开机自启、凭据读写、锁屏监听、卸载残留、Inno Setup 与 VC 运行库。自动切换只允许通过现有 Clash Verge Rev / Mihomo 本机命名管道。
4. 对照 docs/PORTING.md 检查普通与星标固定请求、登录保护、免打扰、重连、切换和回退。没有明确联调许可时只使用虚构数据及模拟传输，禁止访问个人配置、真实群或修改在用代理。
5. 运行源码检查，报告提交、系统、架构、测试结果、安装包文件名与摘要，分开列出未验证项目和剩余风险。未经许可不要推送或发布。
