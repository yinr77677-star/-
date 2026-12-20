"""MessageBridge's one-operation worker. Only the owning app may read these pipes."""
from __future__ import annotations

import sys

# Controller probes do not need to start a Telegram client or load a session.
if __name__ == "__main__" and sys.argv[1:] == ["--controller"]:
    if not getattr(sys, "frozen", False):
        from pathlib import Path
        sys.path.insert(0, str(Path(__file__).resolve().parent))
    from proxy_control import main as controller_main
    sys.exit(controller_main())

import asyncio
import os
import threading
import contextlib
import json
import logging
import re
import signal
import ssl
import time
import unicodedata
import warnings
from datetime import datetime, timezone

import aiohttp
import certifi
from python_socks import ProxyError
from python_socks.async_.asyncio import Proxy  # Include the async backend in frozen builds.
from telethon import TelegramClient, errors, events, functions, types, utils
from telethon.sessions import StringSession

HEARTBEAT_INTERVAL = 10
HEARTBEAT_TIMEOUT = 8
STARTUP_TIMEOUT = 12
GENERIC_REMINDER = "🔔 你有一条新消息"
FAVORITE_REMINDER = "⭐ 你有一条新消息"
TEST_REMINDER = "✅ 消息桥连接成功\n消息提醒服务已就绪。"
MAX_FAVORITES = 2000
CONTACT_BATCH = 48


class Problem(Exception):
    """All text sent through this exception is local, safe for display."""

    def __init__(self, code, description, reason=None, number=None):
        super().__init__(description)
        self.code = code
        self.reason = reason or code
        self.number = number

    def diagnostic(self):
        # Don't pass through remote messages, URLs, headers, names or tracebacks.
        fields = {"reason": self.reason}
        if type(self.number) is int and -1 <= self.number <= 999999:
            fields["number"] = self.number
        return fields


def emit(event, **data):
    # Only this function writes to stdout. Never send request data or exception text.
    print(json.dumps({"event": event, **data}, ensure_ascii=True), flush=True)


def webhook_url(raw):
    if isinstance(raw, str) and re.fullmatch(
        r"https://qyapi\.weixin\.qq\.com/cgi-bin/webhook/send\?key=[A-Za-z0-9._~-]+", raw
    ):
        return raw
    raise Problem("webhook", "请填写完整的企业微信群机器人 Webhook 地址。")


def proxy_settings(value):
    if value is None:
        return None
    if isinstance(value, dict):
        kind, host, port = (value.get(k) for k in ("proxy_type", "addr", "port"))
        if (kind in ("socks5", "http") and isinstance(host, str)
                and re.fullmatch(r"[A-Za-z0-9._:-]+", host)
                and type(port) is int and 1 <= port <= 65535):
            return dict(proxy_type=kind, addr=host, port=port, rdns=True)
    raise Problem("proxy", "请检查代理类型、主机和端口。")


def make_client(config):
    api_id, api_hash = config.get("api_id"), config.get("api_hash")
    if not (type(api_id) is int and 0 < api_id < 2**31 and isinstance(api_hash, str)
            and re.fullmatch(r"[0-9a-fA-F]{32}", api_hash)):
        raise Problem("config", "请检查 Telegram API ID 和 API Hash。")
    session = StringSession()
    if config["cmd"] in ("run", "logout", "contacts"):
        value = config.get("session")
        try:
            if not isinstance(value, str) or not value:
                raise ValueError
            session = StringSession(value)
            if not session.auth_key:
                raise ValueError
        except Exception:
            raise Problem("auth", "未找到有效的 Telegram 登录信息，请重新扫码。") from None
    return TelegramClient(
        session, api_id, api_hash, proxy=proxy_settings(config.get("proxy")),
        device_model="MessageBridge · " + {"darwin": "Mac", "win32": "Windows"}.get(sys.platform, "Linux"), app_version="1.0.6",
        connection_retries=2, retry_delay=1, request_retries=2,
        timeout=10, auto_reconnect=True, flood_sleep_threshold=0,
        raise_last_call_error=True,
    )


def display_name(user):
    return " ".join(utils.get_display_name(user).split())[:128] or "Telegram 用户"


async def login(client, passwords):
    """Only this explicitly requested operation can obtain a new authorization."""
    while True:
        try:
            qr = await asyncio.wait_for(client.qr_login(), 25)
            ttl = max(1, (qr.expires - datetime.now(timezone.utc)).total_seconds())
            waiter = asyncio.create_task(qr.wait(timeout=ttl))
            try:
                # Register Telethon's UpdateLoginToken handler before publishing the QR.
                await asyncio.sleep(0)
                emit("qr", url=qr.url)
                return await asyncio.wait_for(waiter, ttl + 30)
            except (asyncio.TimeoutError, errors.AuthTokenExpiredError,
                    errors.AuthTokenInvalidError, errors.AuthTokenAlreadyAcceptedError):
                # A scan may have landed exactly as the previous QR was expiring.
                user = await asyncio.wait_for(client.get_me(), 20)
                if user is not None:
                    return user
            finally:
                if not waiter.done():
                    waiter.cancel()
                await asyncio.gather(waiter, return_exceptions=True)
        except errors.SessionPasswordNeededError:
            break

    invalid = False
    while True:
        emit("password", invalid=invalid)
        password = await passwords.get()
        try:
            if password:
                return await asyncio.wait_for(client.sign_in(password=password), 45)
        except (errors.PasswordHashInvalidError, errors.PasswordEmptyError):
            pass
        finally:
            del password
        invalid = True


def tls_context():
    return ssl.create_default_context(cafile=certifi.where())


class WeCom:
    def __init__(self, http, url):
        self.http = http
        self.url = url
        self.tls = tls_context()
        self.lock = asyncio.Lock()

    async def send(self, text):
        # Even a future formatting error must not send arbitrary chat data.
        if text not in (GENERIC_REMINDER, FAVORITE_REMINDER):
            raise Problem("config", "提醒未通过隐私检查。", "format")
        await self._post(text)

    async def _post(self, text):
        try:
            async with self.http.post(
                self.url, json={"msgtype": "text", "text": {"content": text}},
                allow_redirects=False, ssl=self.tls, timeout=aiohttp.ClientTimeout(total=12),
            ) as response:
                if response.status != 200:
                    raise Problem("webhook", "企业微信请求未成功，请检查机器人地址和网络。",
                                  "http", response.status)
                result = await response.json(content_type=None)
        except asyncio.TimeoutError:
            # A timed-out POST may have reached WeCom. Do not automatically duplicate it.
            raise Problem("webhook", "连接企业微信超时，请核对群内是否收到消息。", "timeout") from None
        except (aiohttp.ClientSSLError, ssl.SSLError):
            raise Problem("webhook", "企业微信证书验证失败，请检查网络与系统时间。", "tls") from None
        except aiohttp.ClientConnectorDNSError:
            raise Problem("webhook", "企业微信域名解析失败，请检查网络。", "dns") from None
        except (aiohttp.ClientError, OSError):
            raise Problem("webhook", "连接企业微信失败，请检查网络。", "wecomNetwork") from None
        except ValueError:
            raise Problem("webhook", "企业微信返回了无法识别的响应。", "response") from None
        code = result.get("errcode") if isinstance(result, dict) else None
        if type(code) is not int:
            raise Problem("webhook", "企业微信返回了无法识别的响应。", "response")
        if code != 0:
            if code in (45009, 45033):
                raise Problem("webhook", "企业微信机器人发送过于频繁，请稍后重试。", "rate", code)
            raise Problem("webhook", "企业微信未接受消息，请检查 Webhook 和机器人权限。", "rejected", code)


def alert_text(config):
    """Only fixed operational notices can use the alert channel."""
    kinds = {
        "down": "⚠️ 消息桥连接中断\n已断开 {elapsed}，正在尝试重新连接。",
        "up": "✅ 消息桥已恢复\n本次中断 {elapsed}，消息提醒已恢复。",
        "summary": "✅ 消息桥已恢复\n此前中断 {elapsed}，消息提醒已恢复。",
        "auth": "⚠️ 登录状态异常\n请打开消息桥重新登录。",
        "flood": "⚠️ 消息提醒暂时受限\n请稍后再试。",
        "service": "⚠️ 消息提醒服务异常\n请打开消息桥检查运行状态。",
    }
    kind, duration, ms = config.get("kind"), config.get("duration"), config.get("ms")
    switched, auto = config.get("switched"), config.get("auto")
    if (config.keys() - {"cmd", "webhook", "kind", "duration", "ms", "switched", "auto"}
            or not isinstance(kind, str) or kind not in kinds
            or type(duration) is not int or not 0 <= duration < 2**31
            or (ms is not None and (type(ms) is not int or not 0 <= ms <= 60000))
            or type(switched) is not bool or type(auto) is not bool):
        raise Problem("config", "告警参数无效。")

    # Diagnostics remain local, even for clients that supply these fields.
    minutes, seconds = divmod(duration, 60)
    hours, minutes = divmod(minutes, 60)
    elapsed = (f"{hours} 小时 " if hours else "") + (f"{minutes} 分钟 " if minutes else "")
    return kinds[kind].format(elapsed=f"{elapsed}{seconds} 秒")


def contact_label(user):
    """Only used by the local picker. Never read phone numbers or handles."""
    name = " ".join(part for part in (user.first_name, user.last_name) if part)
    # Names are user-controlled. Reject control characters, links, handles and
    # phone-like digit sequences, including common full-width spellings.
    normalized = "".join(unicodedata.normalize("NFKC", name).split())
    if (not name.strip()
            or any(unicodedata.category(ch).startswith("C") or ch in "\u2028\u2029"
                   for ch in name)
            or re.search(r"[@:/\\]|[\w-][.。]\w", normalized)
            or normalized.isdigit() or sum(ch.isdigit() for ch in normalized) >= 7):
        return "联系人"
    return " ".join(name.split())[:64]


def valid_id(value):
    return type(value) is int and 0 < value < 2**63


def favorite_ids(values):
    if (not isinstance(values, list) or len(values) > MAX_FAVORITES
            or not all(valid_id(value) for value in values)):
        raise Problem("config", "请检查特别关注名单。")
    return frozenset(values)


async def send_contacts(client, user_id, request_id):
    """Use the verified session only. Never send a contact to the webhook."""
    try:
        result = await asyncio.wait_for(client(functions.contacts.GetContactsRequest(hash=0)), 12)
        if not isinstance(result, types.contacts.Contacts):
            raise ValueError
        ids = {entry.user_id for entry in result.contacts if valid_id(entry.user_id)}
        items = []
        for user in result.users:
            if (isinstance(user, types.User) and valid_id(user.id) and user.id in ids
                    and user.id != user_id and not (user.is_self or user.bot or user.deleted)):
                ids.remove(user.id)
                items.append({"id": user.id, "name": contact_label(user)})
    except Exception:
        emit("contacts_error", request_id=request_id)
        return

    for offset in range(0, max(1, len(items)), CONTACT_BATCH):
        end = offset + CONTACT_BATCH
        emit("contacts", request_id=request_id, user_id=user_id,
             items=items[offset:end], done=end >= len(items))
        if end < len(items):
            await asyncio.sleep(0)


class RunState:
    """Per-run controls survive reconnects. The connected client does not."""

    def __init__(self, config):
        self.favorites = favorite_ids(config.get("favorite_ids", []))
        self.client = self.user_id = self.pending = None

    def request_contacts(self, request_id):
        if not valid_id(request_id):
            return
        if self.client is None or (self.pending is not None and not self.pending.done()):
            emit("contacts_error", request_id=request_id)
            return
        self.request_id = request_id
        self.pending = asyncio.create_task(send_contacts(self.client, self.user_id, request_id))

    async def detach(self):
        self.client = self.user_id = None
        if self.pending is not None:
            self.pending.cancel()
            await asyncio.gather(self.pending, return_exceptions=True)
            if self.pending.cancelled():
                emit("contacts_error", request_id=self.request_id)
            self.pending = None


async def is_muted(client, event, chat):
    peer = await event.get_input_chat()
    if peer is None:
        return None
    settings = await client(functions.account.GetNotifySettingsRequest(types.InputNotifyPeer(peer)))
    until = settings.mute_until
    if until is None:
        # No per-chat override; respect the category default as well.
        if isinstance(chat, types.User):
            category = types.InputNotifyUsers()
        elif getattr(chat, "broadcast", False):
            category = types.InputNotifyBroadcasts()
        else:
            category = types.InputNotifyChats()
        until = (await client(functions.account.GetNotifySettingsRequest(category))).mute_until
    if isinstance(until, datetime):
        until = until.timestamp()
    if until is None:
        return False
    return not isinstance(until, (int, float)) or until >= 2**31 - 1 or until > time.time()


async def prepare(client, event, filter_muted, favorite_ids=(), owner_id=None):
    msg = event.message
    source = getattr(getattr(msg, "fwd_from", None), "from_id", None)
    # Preserve both timers: chat auto-delete applies to the whole message,
    # while a view-once or self-destructing photo/video has its own media TTL.
    if (isinstance(msg, types.MessageService)
            or any(uid in (777000, 42777) for uid in
                   (event.chat_id, event.sender_id, getattr(source, "user_id", None)))
            or getattr(msg, "noforwards", False) or getattr(msg, "ttl_period", None)
            or getattr(getattr(msg, "media", None), "ttl_seconds", None)):
        emit("skipped", reason="protected")
        return None
    chat = await event.get_chat()
    if (not isinstance(chat, (types.User, types.Channel, types.Chat))
            or getattr(chat, "left", False) or getattr(chat, "deactivated", False)
            or getattr(chat, "noforwards", False)):
        emit("skipped", reason="unavailable")
        return None
    if filter_muted:
        try:
            muted = await is_muted(client, event, chat)
        except (errors.FloodWaitError, asyncio.TimeoutError, Problem):
            raise
        except Exception:
            raise Problem("telegram", "无法确认免打扰设置，已暂停本条投递。", "notify") from None
        if muted is None:
            emit("skipped", reason="unavailable")
            return None
        if muted:
            emit("skipped", reason="muted")
            return None
    # Telethon marks group and channel sender IDs negative. Match only
    # the actual personal author, never a forwarded author or a chat ID.
    sender_id = event.sender_id
    if (not valid_id(sender_id) or sender_id == owner_id or sender_id not in favorite_ids
            or getattr(msg, "out", False) or getattr(msg, "post", False)):
        return GENERIC_REMINDER
    if isinstance(chat, types.Channel) and (chat.broadcast or not (chat.megagroup or chat.gigagroup)):
        return GENERIC_REMINDER
    if isinstance(chat, types.User) and (sender_id != chat.id or chat.is_self or chat.bot or chat.deleted):
        return GENERIC_REMINDER
    return FAVORITE_REMINDER


async def forward(client, target, event, filter_muted, favorite_ids=(), owner_id=None):
    stage = "telegram"
    try:
        reminder = await asyncio.wait_for(prepare(client, event, filter_muted, favorite_ids, owner_id), 20)
        if reminder is None:
            return
        stage = "wecom"
        async with target.lock:
            await target.send(reminder)
    except Problem as exc:
        emit("delivery", ok=False, message=str(exc), sent=0, **exc.diagnostic())
    except errors.FloodWaitError as exc:
        emit("delivery", ok=False, reason="flood", number=exc.seconds,
             message="Telegram 请求过于频繁，本条未发送。")
    except asyncio.TimeoutError:
        emit("delivery", ok=False, reason="lookupTimeout" if stage == "telegram" else "timeout",
             message="提醒请求超时，未确认送达。", sent=0)
    except Exception:
        # Never forward if Telegram privacy checks cannot be completed.
        emit("delivery", ok=False, message="未能确认消息状态或发送提醒。", reason=stage, sent=0)
    else:
        emit("delivery", ok=True, message="已向企业微信发送提醒。")


async def listen(client, target, filter_muted, user, ms, state=None):
    state = state or RunState({})

    async def handler(event):
        await forward(client, target, event, filter_muted, state.favorites, user.id)

    client.add_event_handler(handler, events.NewMessage())
    monitor = asyncio.create_task(client.run_until_disconnected())
    try:
        state.client, state.user_id = client, user.id
        emit("online", name=display_name(user), user_id=user.id, ms=ms)
        next_tick = time.monotonic() + HEARTBEAT_INTERVAL
        while True:
            done, _ = await asyncio.wait({monitor}, timeout=max(0, next_tick - time.monotonic()))
            if done:
                await monitor
                raise ConnectionError
            # Measure authenticated round trips, independent of message traffic.
            # Reset the interval from each start so wake never causes a burst.
            started = time.monotonic()
            next_tick = started + HEARTBEAT_INTERVAL
            await asyncio.wait_for(client(functions.updates.GetStateRequest()), HEARTBEAT_TIMEOUT)
            emit("heartbeat", ms=round((time.monotonic() - started) * 1000))
    finally:
        await state.detach()
        if not monitor.done():
            monitor.cancel()
        await asyncio.gather(monitor, return_exceptions=True)


async def telegram(config, passwords, target, state=None):
    cmd = config["cmd"]
    expected = config.get("expected_user_id")
    if cmd == "contacts" or (cmd in ("run", "logout") and "expected_user_id" in config):
        if not valid_id(expected):
            raise Problem("config", "保存的 Telegram 账号信息无效。")
    client = make_client(config)
    try:
        # A background connection attempt and its identity check share one budget.
        # Interactive login and explicit probes keep their original timeouts.
        deadline = time.monotonic() + STARTUP_TIMEOUT
        await asyncio.wait_for(client.connect(), STARTUP_TIMEOUT if cmd == "run" else 40)
        if cmd == "probe":
            emit("probed")
        elif cmd == "login":
            user = await login(client, passwords)
            session = client.session.save()
            if not session:
                raise Problem("auth", "未完成登录，请重新扫码。")
            emit("authorized", session=session, name=display_name(user), user_id=user.id)
        else:
            started = time.monotonic()
            timeout = max(0, deadline - started) if cmd == "run" else 25
            user = await asyncio.wait_for(client.get_me(), timeout)
            ms = round((time.monotonic() - started) * 1000)
            if user is None:
                raise Problem("auth", "Telegram 会话已失效，请重新扫码。")
            if expected is not None and user.id != expected:
                raise Problem("config", "Telegram 会话和已保存的账号不一致，操作已取消。")
            if cmd == "contacts":
                await send_contacts(client, user.id, config["request_id"])
            elif cmd == "logout":
                if not await asyncio.wait_for(client.log_out(), 25):
                    # Telethon returns False for any RPC error. Check for a concurrent
                    # revocation before asking the GUI to retain the local credentials.
                    if await asyncio.wait_for(client.get_me(), 25) is None:
                        raise Problem("auth", "Telegram 会话已失效，请重新扫码。")
                    raise Problem("network", "Telegram 未确认注销，请检查网络后重试。")
                emit("logged_out")
            else:
                await listen(client, target, config.get("filter_muted", True), user, ms,
                             state or RunState(config))
    finally:
        with contextlib.suppress(Exception):
            await asyncio.wait_for(client.disconnect(), 2 if cmd == "run" else 5)


async def supervise(config, passwords, target, state=None):
    delay = 3
    while True:
        start = time.monotonic()
        try:
            await telegram(config, passwords, target, state)
            return
        except (errors.ApiIdInvalidError, errors.ApiIdPublishedFloodError):
            raise Problem("config", "Telegram 拒绝了此应用，请检查 API ID 和 API Hash。") from None
        except (errors.UnauthorizedError, errors.AuthKeyDuplicatedError):
            raise Problem("auth", "Telegram 登录已失效，请重新扫码。") from None
        except (errors.FloodError, errors.PhonePasswordFloodError) as exc:
            reason = "flood"
            retry = max(5, getattr(exc, "seconds", 59) + 1)
            if config["cmd"] != "run":
                raise Problem("network", f"Telegram 请求过于频繁，请在 {retry} 秒后重试。",
                              reason, retry) from None
        except (OSError, asyncio.TimeoutError, ProxyError, errors.RPCError, errors.AuthKeyNotFound) as exc:
            if isinstance(exc, errors.AuthKeyNotFound):
                # Telegram may only temporarily fail to recognize a valid session.
                reason = "auth"
            elif isinstance(exc, errors.RPCError):
                reason = "rpc"
            elif isinstance(exc, ProxyError) or config.get("proxy"):
                reason = "proxy"
            else:
                reason = "network"
            if config["cmd"] != "run":
                if reason == "auth":
                    raise Problem("network", "Telegram 暂时无法确认登录状态，请稍后重试。", reason) from None
                if reason == "rpc":
                    raise Problem("network", "Telegram 暂时无法处理请求，请稍后重试。", reason) from None
                if reason == "proxy":
                    raise Problem("proxy", "连接 Telegram 失败，请检查代理和网络。") from None
                raise Problem("network", "连接 Telegram 失败，请检查网络或配置代理。") from None
            if time.monotonic() - start > 120:
                delay = 3
            retry = delay
            delay = min(delay * 2, 90)
        emit("retry", seconds=retry, reason=reason)
        await asyncio.sleep(retry)


async def perform(config, passwords, state=None):
    cmd = config.get("cmd")
    if cmd == "contacts":
        request_id = config.get("request_id")
        if not valid_id(request_id):
            raise Problem("config", "联系人请求无效。")
        try:
            await telegram(config, None, None)
        except Exception:
            emit("contacts_error", request_id=request_id)
        return
    if cmd not in ("test", "alert", "probe", "run", "login", "logout"):
        raise Problem("config", "操作无效，请重新打开应用。")
    if type(config.get("filter_muted", True)) is not bool:
        raise Problem("config", "请检查免打扰设置。")
    if cmd in ("test", "alert", "run"):
        url = webhook_url(config.get("webhook"))
        notice = alert_text(config) if cmd == "alert" else TEST_REMINDER
        async with aiohttp.ClientSession(trust_env=False, cookie_jar=aiohttp.DummyCookieJar()) as http:
            target = WeCom(http, url)
            if cmd in ("alert", "test"):
                # Only fixed service notices bypass the two ordinary templates.
                await target._post(notice)
                emit("alerted" if cmd == "alert" else "tested")
            else:
                await supervise(config, passwords, target, state or RunState(config))
    else:
        await supervise(config, passwords, None)


async def read_command(reader):
    line = await reader.readline()
    if not line:
        return {"cmd": "stop"}
    try:
        data = json.loads(line)
        if not isinstance(data, dict):
            raise ValueError
        return data
    except (ValueError, UnicodeError):
        raise Problem("config", "无法读取应用指令。") from None


async def control(reader, passwords, state=None):
    while True:
        command = await read_command(reader)
        if command.get("cmd") == "stop":
            return
        if state is not None:
            if command.get("cmd") == "contacts":
                state.request_contacts(command.get("request_id"))
            elif command.get("cmd") == "set_favorites":
                try:
                    state.favorites = favorite_ids(command.get("favorite_ids"))
                except Problem:
                    state.favorites = frozenset()
        elif command.get("cmd") == "password" and isinstance(command.get("password"), str):
            await passwords.put(command.pop("password"))


async def serve(reader):
    config = await read_command(reader)
    if config.get("cmd") == "stop":
        return
    passwords = asyncio.Queue(maxsize=1)
    state = RunState(config) if config.get("cmd") == "run" else None
    job = asyncio.create_task(perform(config, passwords, state))
    commands = asyncio.create_task(control(reader, passwords, state))
    try:
        done, _ = await asyncio.wait((commands, job), return_when=asyncio.FIRST_COMPLETED)
        if commands in done:
            await commands
        else:
            await job
    finally:
        for task in (job, commands):
            task.cancel()
        await asyncio.gather(job, commands, return_exceptions=True)


class WindowsPipe:
    """Anonymous pipes do not support the Unix event-loop APIs on Windows.

    A demand-driven daemon reads one bounded line at a time, without holding
    Python's stdin lock or blocking interpreter shutdown if a job finishes first.
    """
    def __init__(self, fd):
        self.fd = fd
        self.pending = bytearray()

    def _read(self):
        while b"\n" not in self.pending:
            block = os.read(self.fd, 4096)
            if not block:
                break
            self.pending.extend(block)
            if len(self.pending) > 65536 and b"\n" not in self.pending:
                raise ValueError("oversized line")
        line, end, self.pending = self.pending.partition(b"\n")
        if len(line) > 65535:
            raise ValueError("oversized line")
        return bytes(line + end)

    async def readline(self):
        loop = asyncio.get_running_loop()
        future = loop.create_future()

        def complete(line):
            if not future.done():
                if line is None:
                    future.set_exception(Problem("config", "无法读取应用指令。"))
                else:
                    future.set_result(line)

        def read():
            try:
                line = self._read()
            except (OSError, ValueError):
                line = None
            with contextlib.suppress(RuntimeError):
                loop.call_soon_threadsafe(complete, line)

        threading.Thread(target=read, daemon=True).start()
        return await future


async def main():
    if sys.platform == "win32":
        import msvcrt
        fd = sys.stdin.fileno()
        msvcrt.setmode(fd, os.O_BINARY)
        await serve(WindowsPipe(fd))
        return
    loop = asyncio.get_running_loop()
    current = asyncio.current_task()
    for sig in (signal.SIGTERM, signal.SIGINT):
        loop.add_signal_handler(sig, current.cancel)
    reader = asyncio.StreamReader()
    pipe, _ = await loop.connect_read_pipe(lambda: asyncio.StreamReaderProtocol(reader), sys.stdin.buffer)
    try:
        await serve(reader)
    finally:
        pipe.close()


async def check_reminder_privacy():
    """Exercise the packaged worker's actual message preparation without a session."""
    from types import SimpleNamespace

    async def get_chat():
        return chat

    private = types.User(7, first_name="hidden name")
    group = types.Chat(9, "hidden group", None, 1, None, 1)
    large = types.Channel(11, "hidden supergroup", None, None, megagroup=True)
    channel = types.Channel(10, "hidden channel", None, None, broadcast=True)
    msg = SimpleNamespace(fwd_from=SimpleNamespace(from_id=types.PeerUser(9)))
    event = SimpleNamespace(message=msg, get_chat=get_chat)
    bell, star = "\U0001f514 你有一条新消息", "\u2b50 你有一条新消息"
    for chat, event.sender_id, msg.out, favorites, expected in (
            (private, 7, False, [], bell), (private, 7, False, [7], star),
            (group, 7, False, [9], bell), (group, 7, False, [7], star),
            (large, 7, False, [7], star), (large, -7, False, [7], bell),
            (group, 7, True, [7], bell), (channel, 7, False, [7], bell)):
        event.chat_id = utils.get_peer_id(chat)
        if await prepare(None, event, False, favorite_ids(favorites)) != expected:
            raise RuntimeError("Privacy reminder self-test failed")
    for kind in ("down", "up", "summary", "auth", "flood", "service"):
        text = alert_text(dict(kind=kind, duration=30, ms=211, switched=True, auto=True))
        if "telegram" in text.casefold() or "211" in text or "代理" in text:
            raise RuntimeError("Alert privacy self-test failed")
    if TEST_REMINDER != "✅ 消息桥连接成功\n消息提醒服务已就绪。":
        raise RuntimeError("Fixed notification self-test failed")


if __name__ == "__main__":
    logging.disable(logging.CRITICAL)
    warnings.simplefilter("ignore")
    try:
        if sys.argv[1:] in (["--self-test"], ["--check-reminder-privacy"]):
            tls_context()
            assert callable(Proxy.create) and isinstance(StringSession(), StringSession)
            asyncio.run(check_reminder_privacy())
            if sys.argv[1] == "--self-test":
                emit("selftest", ok=True)
            else:
                emit("reminder_privacy", ok=True, policy=3)
        else:
            asyncio.run(main())
    except (asyncio.CancelledError, BrokenPipeError, KeyboardInterrupt):
        pass
    except Problem as problem:
        emit("error", code=problem.code, message=str(problem), **problem.diagnostic())
    except Exception:
        emit("error", code="other", message="暂时无法完成操作，请稍后重试。")
        sys.exit(1)
