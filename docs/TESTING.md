# 测试指南

所有命令在仓库根目录执行。先按[开发指南](FLUTTER.md)准备环境。自动测试使用虚构事件、模拟机器人和虚拟代理，不需要个人会话、真实 Webhook 或生产代理。首次安装工具和依赖可能联网。

## 选择测试范围

| 目的 | 命令 | 通过标准 |
| --- | --- | --- |
| 快速验证引擎逻辑 | 已安装 [引擎依赖](../engine/requirements.txt) 的 Python 环境运行 `python3 -I -B scripts/test-engine.py` | 全部通过 |
| 三端 Flutter 客户端 | 按对应系统运行 `scripts/flutter/desktop.py test`，Mac 也可用 `make test` | Python 测试、Flutter 分析、界面、状态、进程通信及桌面服务测试通过 |
| 三端预览包 | 同一脚本的 `preview` 命令 | 产物带 `-preview` 后缀，应用未内置凭据，无法登录 |
| 三端授权包 | 发布者准备好[私有构建输入](FLUTTER.md#配置与分发)后运行 `build` | 在无配置文件的干净系统中可进入扫码流程，按[桌面实测清单](PORTING.md)记录结果 |
| 原 Mac Swift 测试 | `make legacy-test` | 分别检查 arm64、x86_64 的 Python 与 Swift 结果 |
| 核验原 Swift 交付文件 | `make legacy-macos` 后执行下方检查 | 内置引擎、隐私策略、签名完整性、镜像校验均通过 |

开发机为安装了 Rosetta 的 Apple Silicon Mac。双架构测试覆盖转译运行的 Intel 程序，Intel 原生设备上的安装与启动仍需另测。单独运行 Python 用例只能验证引擎。CI 不使用生产账号。

## 回归用例入口

| 测试代码 | 重点 |
| --- | --- |
| [test_compile_app.py](../scripts/flutter/test_compile_app.py) 与 [compiled_keys_test.dart](../clients/flutter/test/data/compiled_keys_test.dart) | 私有文件验证、凭据编译和预览模式隔离，使用模拟数据 |
| [test_bridge.py](../engine/tests/test_bridge.py) | 扫码刷新、密码重试、停止、账号核对、免打扰、受保护内容、名单、Webhook 请求体和错误、告警、心跳与重连 |
| [test_reminder_events.py](../engine/tests/test_reminder_events.py) | 实际发送者与联系人标记的区别，群聊、频道、匿名身份 |
| [main.swift](../clients/macos/Tests/main.swift) 与 [FavoriteDataTests.swift](../clients/macos/Tests/FavoriteDataTests.swift) | 代理和 URL 校验、密码显隐、日志脱敏、统计跨日、名单筛选与数据校验 |
| [GuardTests.swift](../clients/macos/Tests/GuardTests.swift) 与 [MihomoTests.swift](../clients/macos/Tests/MihomoTests.swift) | 模拟时钟、断线和恢复去重、节点切换、回退与手动优先 |

修改过滤或模板时，先在模拟 HTTP 层对比完整请求。分别断言普通和星标内容**逐字相同**于[规定文案](ARCHITECTURE.md)，被过滤的事件发出零次请求，超时没有重复投递。状态通知与手动测试独立验证。检查日志中没有模拟敏感字段。

## 复查最终应用和镜像

以下命令仅适用于原 Swift 1.0.6 本机版。可在自动构建失败时单独定位是哪一层出了问题。

```bash
set -e
app="$PWD/dist/macos/消息桥.app"
for cpu in arm64 x86_64; do
  /usr/bin/arch "-$cpu" "$app/Contents/MacOS/MessageBridge" --check-engine
done
python3 -I -B scripts/macos/verify-engine.py --reminders-only "$app/Contents/Helpers"
/usr/bin/codesign --verify --strict --deep "$app"
/usr/bin/hdiutil verify "$PWD/dist/macos/消息桥-1.0.6.dmg"
```

启动自检与隐私自检用途不同。两个内置引擎的 `--check-reminder-privacy` 都必须返回 `{"event":"reminder_privacy","ok":true,"policy":3}`。若失败，请从本次提交重建引擎和应用，不要沿用旧缓存或降低检查条件。签名与镜像通过仍需核对[发布条件](RELEASE.md)。

## 真机验收单

仅在有授权的独立环境进行。使用测试账号和专用测试群。**点击测试会向群成员发出可见消息**，确认目标后再主动触发。开启监听和群运行通知前也要核对目标群。切换代理的场景只在隔离测试组执行。

- [ ] Apple Silicon 和 Intel 各记录系统版本、应用版本、提交号、镜像摘要、通过或失败及复现步骤。没有实测的项目标为「未验证」。
- [ ] 全新安装无个人登录、Webhook 或名单，自动换节点和群运行通知默认关闭。相同应用标识下升级保留原有测试账号与偏好。
- [ ] 扫码、两步验证、重新打开、退出登录和换账号正常。密码显隐保留输入，切换账号后看不到上一账号的日志和名单。
- [ ] 普通与星标事件各投递一次，静音及受保护消息均无提醒。清空名单并保存后恢复普通提醒。测试消息和状态通知不增加消息计数。
- [ ] 关窗、锁屏和熄屏时保持联网可继续监听。停止提醒释放防空闲休眠请求。退出后没有残留的监听进程。
- [ ] 在默认阈值下，短暂断线无提醒，持续 30 秒触发一次告警，恢复只提示一次。无网时检查本机提示和恢复汇总。
- [ ] 换节点每轮最多 3 次，成功后保留，失败后回退并等 60 秒。手动改选优先。Webhook 错误、限流和登录失效不触发换节点。

报告只记脱敏后的结果与数值。发现异常按[故障排查](TROUBLESHOOTING.md)定位。
