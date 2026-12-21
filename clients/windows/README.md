# Windows 10 / 11 x64

客户端位于 [Flutter 工程](../flutter/)，[原生 runner](../flutter/windows/) 处理宿主集成。进入仓库根目录运行 `py -3.13 scripts/flutter/desktop.py preview` 验证无凭据预览包。授权发布者按[编译期凭据说明](../../docs/FLUTTER.md#配置与分发)准备好私有文件后，将 `preview` 换为 `run` 进行调试，换为 `build` 生成可登录的安装包。参阅[工具链](../../docs/FLUTTER.md)和[续开发任务](../../prompts/windows.md)。
