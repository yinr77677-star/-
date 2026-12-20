# 消息桥 · 桌面端与引擎协议

以 [bridge.py](../engine/bridge.py) 的 `serve`、`perform`、`control` 和 [Flutter 管道](../clients/flutter/lib/data/engine.dart) 为基准，兼容[旧版 Mac 进程管理](../clients/macos/Sources/Services.swift)。系统能力见[验收标准](PORTING.md)。

## 进程生命周期

常规监听在 Windows 用读取线程衔接事件循环，macOS 和 Linux 使用异步管道。按 UTF-8 解析字节，Windows 端不依赖系统代码页。

- 主程序按绝对路径启动私有子进程，禁用 Shell。重定向 stdin 和 stdout，异步排空 stderr。每行一个 UTF-8 JSON 对象，无 BOM，以 LF 结束并立即刷新。接收兼容 CRLF、拆包、连续多行。单个写入队列，命令正文小于 60,000 字节，未成行接收缓存上限 128 KiB。原始管道内容不得写入日志。
- 一个进程只接收一条首命令。保持输入端打开直到操作完成，提前 EOF 等同停止。成功依据对应事件，退出码 0 也可能已报告业务错误。一次只允许一个进程使用同一会话。更换进程时用代次隔离迟到事件。
- 需要停止时，先发送 `{"cmd":"stop"}`，再关闭写端并等候退出，3 秒仍未退出再终止所属子进程。没有停止确认事件。停止监听保留会话，注销需另发 `logout`。

## 首条命令

字段放在同一层。下表中的「应用」包含正 32 位整数 `api_id`、32 位十六进制字符串 `api_hash` 和可选 `proxy`。「会话」另加 `authorized` 返回的非空 `session` 及同次的 `user_id` 作为 `expected_user_id`。个人 ID 与请求编号均用正 Int64，禁止经过浮点数。示例使用无效占位值。

| `cmd` | 其余字段 | 成功或中间事件 |
|---|---|---|
| `probe` | 应用 | `probed` 只表示可连通 |
| `login` | 应用 | `qr.url` 可刷新，可能有 `password.invalid`，最终 `authorized` 返回 `session,user_id,name` |
| `run` | 会话、`webhook`、`filter_muted`（默认 true）、`favorite_ids`（默认 []） | `online` 返回 `user_id,name,ms`，随后持续输出运行事件 |
| `contacts` | 会话、`request_id` | 暂停时查询，返回 `contacts` 分页或 `contacts_error` |
| `logout` | 会话 | `logged_out` |
| `test` | 仅 `webhook` | 实际向群发固定测试文字，成功为 `tested` |
| `alert` | `webhook,kind,duration,switched,auto`，可选 `ms` | 实际向群发状态提醒，成功为 `alerted` |

```json
{"cmd":"run","api_id":0,"api_hash":"","session":"<会话>","expected_user_id":101,"webhook":"<测试群地址>","proxy":{"proxy_type":"socks5","addr":"127.0.0.1","port":7890},"filter_muted":true,"favorite_ids":[202]}
```

`proxy` 只作用于 Telegram。类型限 `socks5` 或 `http`，主机匹配 `[A-Za-z0-9._:-]+`，端口为 1–65535 整数。直连省略整个字段。修改代理、过滤或机器人后按原运行意愿有序替换监听，取消旧地址的测试和待发通知。

## 向现有进程追加命令

| 所在进程 | 提交内容 | 处理 |
|---|---|---|
| `login` | `{"cmd":"password","password":"<仅内存>"}` | 只响应密码事件，原样保留空白和大小写。若 `invalid=true`，允许重试 |
| `run` | `{"cmd":"contacts","request_id":7}` | 使用当前连接，无需重发会话 |
| `run` | `{"cmd":"set_favorites","favorite_ids":[202]}` | 校验并安全保存后发送全量名单，最多 2,000 人。`[]` 清空。无确认事件，写失败按已保存配置重启监听 |

```json
{"event":"contacts","request_id":7,"user_id":101,"items":[{"id":202,"name":"示例"}],"done":true}
```

一次只查一个联系人请求，每页最多 48 项。仅合并匹配当前请求、进程及账号的结果，按 ID 去重，收到 `done=true` 才完整。遇 `contacts_error`、断开或超过 30 秒，丢弃未完成页并保留原名单。关闭选择器释放联系人，保留正在运行的监听。

## 事件与故障分类

| 事件 | 客户端行为 |
|---|---|
| `online`、`heartbeat` | 首次核对账号，更新 `ms` 与检查时间。启动连接与身份核验共 12 秒，心跳间隔 10 秒、超时 8 秒 |
| `skipped` | `protected / muted / unavailable` 不计失败 |
| `delivery` | 按 `ok` 更新当日成功或失败，成功更新最近送达时间。失败按 `reason` 和可选 `number` 本地分类，不触发换节点 |
| `retry` | 引擎仍在运行，按 `seconds` 等待。`reason=network / proxy` 进入断线保护。`auth / rpc / flood` 保留会话并暂停切换 |
| `error` | 操作终止。仅确认持久会话失效的 `code=auth` 引导重登。`config / proxy / webhook` 提示检查配置。独立测试失败不终止监听。禁止把 `message` 转发到群 |

## 机器人出口

客户端整串校验 `https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=` 加 1–512 个 `[A-Za-z0-9._~-]` 字符。引擎复核格式并执行 HTTPS POST，校验证书、禁止重定向、超时 12 秒。仅 HTTP 200 且响应对象的 `errcode` 为整数 0 算成功。超时不自动重发。

```json
{"msgtype":"text","text":{"content":"🔔 你有一条新消息"}}
```

新消息另一种允许值仅为 `⭐ 你有一条新消息`。测试和状态通知分别复用 `TEST_REMINDER`、`alert_text`，不接受自由文本。`kind` 限 `down/up/summary/auth/flood/service`，`duration` 为 0–2147483647 整秒，`switched` 和 `auto` 为布尔值，`ms` 可省略或为 0–60000 整数。只有中断时长可进入动态文案。

## 本机控制器单次命令

[Flutter 适配器](../clients/flutter/lib/guard/mihomo_controller.dart) 以 `--controller` 单独启动同一工作程序。它从 stdin 读取单条 JSON，输出一条结果后退出。禁止向这个进程传入会话、Webhook 或用户消息。

| `op` | 输入与行为 |
| --- | --- |
| `snapshot` | 指定本机代理 `port`，返回 `revision`、`selected`、`candidates` |
| `test` | 要求端口和快照一致，`names` 最多 12 个，返回可用候选的延迟排序 |
| `select` | 要求端口、版本、当前选择和目标均有效。`restore` 只用于恢复原选择。写入后读取新快照并核对 |

控制器不可用、选择已变化或对端无法验证时取消当前操作。具体字段和接口限制以 [proxy_control.py](../engine/proxy_control.py) 为准。连接成功的最后依据为账号匹配的 `online` 事件。普通启动与退出无需代理控制权限。
