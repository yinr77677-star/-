# 安装包构建与发布核查

## Flutter 三端

按 [Flutter 开发指南](FLUTTER.md#配置与分发)在私有构建机准备授权凭据，运行 `desktop.py build`，确认最终安装包中没有 `Application.json`。在干净测试机打开应用，无需额外文件即可进入登录流程。公开 CI 的 `-preview` 包只供开发验证，不能登录。发布前按平台完成签名、公证、第三方许可核对及[桌面验收](PORTING.md)。

## 原 Swift 1.0.6 本机和朋友试用包

以下命令只针对原 Swift 客户端。产物位于 `dist/macos/`，使用本地临时签名。

| 目的 | 操作 | 交付文件与身份 |
| --- | --- | --- |
| 本机验证 | `make legacy-macos` | `消息桥.app`、`消息桥-1.0.6.dmg`、`消息桥-使用指南.html`。标识 `app.messagebridge.mac`，应用凭据来自当前用户钥匙串。 |
| 小范围试用 | 本机版核验通过后，发布者运行 `make trial` 或双击「生成朋友试用版.command」 | `消息桥-1.0.6-朋友试用.dmg`，内含「消息桥试用版.app」。标识 `app.messagebridge.mac.trial`，独立钥匙串服务。 |
| 正式对外发布 | 另外完成下方签名、公证与验收 | 本仓库未配置发布者证书、公证密钥或自动上传。 |

## 构建前先保留正在测试的版本

- [ ] 用 `git status --short` 和 `git rev-parse HEAD` 核对待构建代码，按 [Git 说明](GIT.md)记录提交与标签。原始快照为 `v1.0.6`，跨平台目录整理版为 `repo-1.0.6`。下述命令适用于整理后的目录。
- [ ] 将已发出的原 DMG 和摘要保存在仓库外有访问控制的归档中，避免与本次新产物混淆。相同显示版本的两次构建也应分别记录提交和摘要。
- [ ] 按[构建指南](BUILD.md)准备工具，核对 `VERSION`、应用信息、使用指南和试用包版本一致。执行 `make legacy-test` 和[产物自检](TESTING.md)。检查应用内 `Contents/Resources/ENGINE-NOTICES.txt` 及相关许可。

## 试用包的额外检查

1. 核实应用归属、分发授权及 [Telegram API 使用条款](https://core.telegram.org/api/terms)。仅在发布工具的交互式隐藏输入中填写获准随本项目分发的 API ID 和 API Hash。不要把它们放到 Git、命令行或构建日志中。
2. 工具校验本机模板、版本及两套引擎，在临时副本写入应用配置，修改标识、重新签名，执行 `--check-trial` 后生成 DMG。同名文件已存在时会停止。原模板不应含 `Contents/Resources/Application.json`。
3. **收件人可以提取试用包中的应用凭据。** 归档与分享范围应限于获授权人员。每位试用者都用自己的账号和机器人，安装包不得包含个人会话、手机号、密码、Webhook、联系人、代理订阅或运行日志。
4. 执行下列命令核验最终镜像并记录摘要。普通本机包改用对应文件名。另行在没有开发者配置的测试用户下核对首次启动和数据隔离。

```bash
image="$PWD/dist/macos/消息桥-1.0.6-朋友试用.dmg"
/usr/bin/hdiutil verify "$image" && /usr/bin/shasum -a 256 "$image"
```

## 正式分发前仍需完成

本地签名完整性检查通过，只能说明相应检查成功。通过互联网传输后，Gatekeeper 可能阻止试用版运行。请遵循 [Apple 公证流程](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) 和 [Mac 安全打开说明](https://support.apple.com/zh-cn/102445)。

- [ ] 在独立发布环境中配置 Developer ID Application 签名、强化运行时和安全时间戳。先签内嵌运行时与可执行组件，再签主应用和分发镜像。检查最终签名，签名后不再替换资源。
- [ ] 提交公证、确认通过、附加并验证公证票据。对实际交付文件重新计算摘要。
- [ ] 从预期分发渠道下载，在保留默认系统安全策略的 Apple Silicon 与 Intel Mac 上分别验证首次打开、升级、退出与卸载。填写[真机验收单](TESTING.md)。未完成的项目明确记录，勿标记为正式发布。

## 出现回归时

暂停分发，保留失败构建的版本、摘要和脱敏复现步骤。先停止提醒并从菜单栏退出，再恢复同一应用标识、已验证且满足当前隐私规则的归档包。1.0.5 及更早版本可能发送身份信息甚至聊天正文，不能作为当前隐私策略的默认回退版本。缺少安全归档时，保持停止状态并从已验证的源码重新构建。
