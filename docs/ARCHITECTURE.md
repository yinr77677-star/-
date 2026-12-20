# 消息桥的工作原理

适用基线为 macOS 1.0.6。Windows 和 Linux 留有开发入口，移植前先读 [平台适配](PORTING.md) 与 [进程协议](PROTOCOL.md)。

## 一条消息经过哪些环节

```text
本机 Swift 主程序 ⇄ 标准输入输出的逐行 JSON ⇄ 本机 Python 引擎
       │                                      │
       ├─ 钥匙串、偏好、日志和计数             ├─ Telethon 连接 Telegram
       ├─ 菜单栏、系统通知、防休眠             ├─ 本地过滤、匹配特别关注
       └─ 可选的 Clash 本地控制                └─ HTTPS → 企业微信群机器人
```

1. 用户扫码登录，按需输入两步验证密码。主程序从钥匙串恢复登录会话，通过管道交给内置引擎。引擎用内存中的 `StringSession` 工作。密码只用于本次验证。
2. 开始提醒时，引擎核对当前账号，接收新消息事件。先排除服务消息、指定的官方安全通知、受保护内容、限时媒体、设置自动删除的消息以及不可用或已退出的会话。默认启用免打扰过滤，静音或无法确认状态时均不推送。
3. 对通过过滤的事件，按**当前实际发送者的个人 ID** 匹配名单。转发消息按转发者判断，原作者不参与匹配。文字、图片、视频和文件共用同一套规则。
4. 引擎向指定的企业微信机器人发送一条文本。仅 HTTP 200 且响应中 `errcode` 为 0 才记为成功。超时不会盲目重发，断线期间的消息不保证补发。

| 通过过滤后的消息 | 群内唯一对应文案 |
| --- | --- |
| 已选中的人发来私聊或以个人身份在群里发言 | ⭐ 你有一条新消息 |
| 其他情况，包括本人、匿名发言、身份不明和频道更新 | 🔔 你有一条新消息 |

**隐私边界**　聊天内容在本机处理。机器人请求不携带原文、昵称、ID、群名、频道名、媒体或转发来源。企业微信仍会收到提醒，群成员能看到时间、频率和星标。测试消息、断线、恢复等运行通知另用固定模板，群内不显示平台名、代理、IP 或错误详情。项目没有自己的消息中转服务。

## 修改功能时先看哪里

| 责任 | 源码入口 |
| --- | --- |
| 启动与菜单栏、页面与生命周期 | [main.swift](../clients/macos/Sources/main.swift)、[BridgeModel.swift](../clients/macos/Sources/BridgeModel.swift)、[Dashboard.swift](../clients/macos/Sources/Dashboard.swift) |
| 扫码、密码、代理、钥匙串和子进程 | [Onboarding.swift](../clients/macos/Sources/Onboarding.swift)、[Services.swift](../clients/macos/Sources/Services.swift) |
| 选择特别关注、保存后更新运行中的名单 | [FavoritesView.swift](../clients/macos/Sources/FavoritesView.swift)、[BridgeModel.swift](../clients/macos/Sources/BridgeModel.swift) |
| 登录、监听、心跳、消息过滤与 HTTPS 投递 | [engine/bridge.py](../engine/bridge.py)，重点查看 `prepare` 和 `forward` |
| 连接保护设置、计时、告警与代理控制 | [ProtectionView.swift](../clients/macos/Sources/ProtectionView.swift)、[ConnectionGuard.swift](../clients/macos/Sources/ConnectionGuard.swift)、[GuardAlerts.swift](../clients/macos/Sources/GuardAlerts.swift)、[Mihomo.swift](../clients/macos/Sources/Mihomo.swift) |
| 运行日志及诊断值限制 | [Journal.swift](../clients/macos/Sources/Journal.swift) |

主程序与引擎之间无需监听本机 HTTP 端口。控制命令可更新名单或停止监听，管道关闭时引擎结束。关闭窗口仍保留菜单栏和后台任务。停止提醒后释放防空闲休眠请求，退出应用后停止监督。电脑真正睡眠、断电或程序被强制退出期间无法持续监测。

## 本机数据与计数口径

- **账号**　登录会话、Webhook 及已选 ID 保存在当前用户的钥匙串。本机版和朋友试用版使用独立应用标识及钥匙串服务。应用级 API 凭据与个人登录会话分开，详见[发布说明](RELEASE.md)。
- **名单**　打开「特别关注」时才查询联系人，姓名仅在内存使用。默认空名单，最多 2,000 人。保存后按 ID 生效，改名或移出通讯录不会自动取消。退出登录会清除名单。
- **日志**　按应用和账号隔离，最近 200 条只保留预定义事件、时间、随机标识和有限诊断数值。退出登录时清除。禁止附加原始管道数据、错误原文、联系人、节点名称和凭据。
- **统计**　「今日提醒」「今日失败」按日统计消息提醒的成功和失败。「最近送达」保留最后成功时间。跳过事件、手动测试、运行状态通知均不计入。

## 故障时如何恢复

Telegram 可使用系统识别或手动设置的 SOCKS5 / HTTP 代理。企业微信请求使用系统网络，独立于应用内的 Telegram 代理。Mac 本机运行状态通知默认开启，自动换节点、群内运行状态通知在全新安装时默认关闭。

1. 监听期间引擎每 10 秒检查连接，单次超时 8 秒。主程序另行监测引擎无响应或退出。网络中断先在原线路重连。
2. 默认持续 30 秒后才告警，可选 15、30、60、120 秒。短暂中断恢复后不打扰。同一次中断对告警去重，恢复后提示一次。完全离线导致群告警无法发送时，恢复后可发送汇总。
3. 仅网络类故障允许自动换节点。开启后通过现有 Clash Verge 本机 Unix Socket 核对规则模式、混合端口和末条 MATCH 指向的手动策略组。每批最多 12 个候选，最多 4 路并发测速。每轮最多切换 3 次，需实际会话恢复才算成功。
4. 成功后保留新节点。失败时尝试恢复原选择，60 秒后再试。发现用户手动改选会停止当轮操作。检查与写入分两次执行，同时操作仍可能发生竞争。切换共享策略组也会改变其他应用的网络出口。
5. 登录失效、限流、服务异常、Webhook 拒收分别处理，均不靠换节点解决。停止提醒会取消待执行的监测与切换任务。
