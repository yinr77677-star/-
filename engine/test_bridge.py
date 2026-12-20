"""Offline tests. Run: python -B -m unittest discover -s engine -v"""
import asyncio
from datetime import datetime, timedelta, timezone
import json
import socket
from types import SimpleNamespace
import unittest
from unittest.mock import AsyncMock, Mock, patch

import bridge as b
from telethon import errors, types


BELL = "\U0001f514 你有一条新消息"
STAR = "\u2b50 你有一条新消息"
HOOK = "https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=example_local"
PROFILE = types.User(id=42, first_name="Test", last_name="User", contact=True)


def qr(result):
    waiter = AsyncMock()
    if isinstance(result, Exception):
        waiter.side_effect = result
    else:
        waiter.return_value = result
    return SimpleNamespace(wait=waiter, url="tg://login?token=placeholder",
                           expires=datetime.now(timezone.utc) + timedelta(seconds=20))


def client():
    fake = AsyncMock()
    fake.get_me.return_value = PROFILE
    fake.session = Mock()
    fake.session.save.return_value = "mock-session"
    fake.add_event_handler = Mock()
    return fake


def event(out=False, **args):
    msg = SimpleNamespace(message="private", out=out, **args)
    return SimpleNamespace(message=msg, chat_id=42, sender_id=42,
                           get_chat=AsyncMock(return_value=PROFILE),
                           get_sender=AsyncMock(return_value=PROFILE),
                           get_input_chat=AsyncMock(return_value=types.InputPeerSelf()))


def http_result(value, status=200):
    response = AsyncMock()
    response.status = status
    response.json.return_value = value
    http = Mock()
    http.post.return_value = AsyncMock()
    http.post.return_value.__aenter__.return_value = response
    return http


class BridgeTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.events = []
        self.use(patch.object(b, "emit", lambda kind, **kw: self.events.append(dict(event=kind, **kw))))
        self.use(patch.object(socket.socket, "connect", side_effect=AssertionError("Offline only")))
        self.use(patch.object(socket, "getaddrinfo", side_effect=AssertionError("Offline only")))

    def use(self, patcher):
        result = patcher.start()
        self.addCleanup(patcher.stop)
        return result

    async def test_in_memory_and_proxy(self):
        config = dict(cmd="probe", api_id=1, api_hash="a"*32,
                      proxy=dict(proxy_type="socks5", addr="127.0.0.1", port=7890))
        c = b.make_client(config)
        self.assertIsInstance(c.session, b.StringSession)
        self.assertEqual(c.session.save(), "")
        self.assertFalse(c.is_connected())
        await c.disconnect()
        with self.assertRaises(b.Problem):
            b.make_client(dict(config, cmd="run", session="invalid"))
        for bad in ("not-a-proxy", {"port": 0}, dict(config["proxy"], port=65536)):
            with self.assertRaises(b.Problem):
                b.proxy_settings(bad)

    async def test_qr_refresh_then_login(self):
        c = client()
        first, second = qr(asyncio.TimeoutError()), qr(PROFILE)
        c.qr_login.side_effect = [first, second]
        c.get_me.return_value = None
        with patch.object(b, "make_client", return_value=c):
            await b.perform({"cmd": "login"}, asyncio.Queue())
        self.assertEqual([e["event"] for e in self.events], ["qr", "qr", "authorized"])
        self.assertEqual(self.events[-1], dict(event="authorized", session="mock-session",
                                               name="Test User", user_id=42))
        c.disconnect.assert_awaited_once()
        c.sign_in.assert_not_awaited()
        c.send_code_request.assert_not_awaited()

    async def test_2fa_invalid_then_accept_through_pipes(self):
        c = client()
        c.qr_login.return_value = qr(errors.SessionPasswordNeededError(None))
        c.sign_in.side_effect = [errors.PasswordHashInvalidError(None), PROFILE]
        reader = asyncio.StreamReader()
        for command in [dict(cmd="login"), dict(cmd="password", password="wrong-value"),
                        dict(cmd="password", password="right-value")]:
            reader.feed_data(json.dumps(command).encode() + b"\n")
        with patch.object(b, "make_client", return_value=c):
            await asyncio.wait_for(b.serve(reader), 2)
        self.assertEqual(self.events[1:3], [dict(event="password", invalid=False),
                                           dict(event="password", invalid=True)])
        self.assertEqual(self.events[-1]["event"], "authorized")
        self.assertNotIn("-value", json.dumps(self.events))
        self.assertEqual(c.sign_in.await_count, 2)

    async def test_stop_and_eof_cancel_scan(self):
        for stop in (True, False):
            reader = asyncio.StreamReader()
            reader.feed_data(b'{"cmd":"login"}\n')
            c = client()
            token = qr(None)
            ready = asyncio.Event()

            async def pending(**kwargs):
                ready.set()
                await asyncio.Future()

            token.wait.side_effect = pending
            c.qr_login.return_value = token
            with patch.object(b, "make_client", return_value=c):
                task = asyncio.create_task(b.serve(reader))
                await asyncio.wait_for(ready.wait(), 1)
                if stop:
                    reader.feed_data(b'{"cmd":"stop"}\n')
                else:
                    reader.feed_eof()
                await asyncio.wait_for(task, 1)
            c.disconnect.assert_awaited_once()
            c.log_out.assert_not_awaited()
        self.assertEqual([e["event"] for e in self.events], ["qr", "qr"])

    async def test_probe_and_logout_distinct(self):
        c = client()
        c.log_out.return_value = True
        with patch.object(b, "make_client", return_value=c):
            await b.perform({"cmd": "probe"}, None)
            c.log_out.assert_not_awaited()
            await b.perform({"cmd": "logout", "expected_user_id": PROFILE.id}, None)
        c.log_out.assert_awaited_once()
        c.sign_in.assert_not_awaited()
        self.assertEqual(self.events, [{"event": "probed"}, {"event": "logged_out"}])

    async def test_account_mismatch_blocks_listening_and_logout(self):
        for cmd in ("run", "logout"):
            c = client()
            with patch.object(b, "make_client", return_value=c):
                with self.assertRaises(b.Problem) as result:
                    await b.supervise(dict(cmd=cmd, expected_user_id=100), None, None)
            self.assertEqual(result.exception.code, "config")
            c.add_event_handler.assert_not_called()
            c.log_out.assert_not_awaited()
            c.disconnect.assert_awaited_once()
        self.assertEqual(self.events, [])

    async def test_account_id_must_be_positive_integer_if_present(self):
        with patch.object(b, "make_client", side_effect=AssertionError):
            for uid in (True, False, 42.0, "42", 0, -1, None):
                with self.assertRaises(b.Problem) as result:
                    await b.supervise(dict(cmd="logout", expected_user_id=uid), None, None)
                self.assertEqual(result.exception.code, "config")

    async def test_logout_revoked_or_not_confirmed(self):
        for replies, code in [([None], "auth"), ([PROFILE, None], "auth"),
                              ([PROFILE, PROFILE], "network"), ([OSError()], "network")]:
            c = client()
            c.get_me.side_effect = replies
            c.log_out.return_value = False
            with patch.object(b, "make_client", return_value=c):
                with self.assertRaises(b.Problem) as result:
                    await b.supervise(dict(cmd="logout", expected_user_id=42), None, None)
            self.assertEqual(result.exception.code, code)
            self.assertEqual(c.log_out.await_count, int(len(replies) == 2))
            c.disconnect.assert_awaited_once()
        self.assertEqual(self.events, [])

    async def test_mute_explicit_and_default(self):
        c = client()
        for val, expected in [(0, False), (2**31 - 1, True),
                              (datetime.now(timezone.utc) + timedelta(days=1), True)]:
            c.return_value = types.PeerNotifySettings(mute_until=val)
            self.assertEqual(await b.is_muted(c, event(), PROFILE), expected)
        c.side_effect = [types.PeerNotifySettings(), types.PeerNotifySettings(mute_until=2**31 - 1)]
        self.assertTrue(await b.is_muted(c, event(), PROFILE))
        self.assertIsInstance(c.await_args.args[0].peer, types.InputNotifyUsers)
        c.side_effect = OSError("private")
        out = b.WeCom(http_result({"errcode": 0}), HOOK)
        await b.forward(c, out, event(), True)
        out.http.post.assert_not_called()
        self.assertFalse(self.events[-1]["ok"])
        self.assertNotIn("private", json.dumps(self.events))

    async def test_restricted_messages_skipped_even_without_mute_filter(self):
        c = client()
        protected = event()
        protected.get_chat.return_value = types.Channel(99, "Private", None, None, noforwards=True)
        left = event()
        left.get_chat.return_value = types.Chat(12, "Left", None, 1, None, 1, left=True)
        official, login, system = event(), event(), event()
        official.chat_id = 777000
        login.sender_id = 42777
        system.message = types.MessageService(id=1, peer_id=types.PeerUser(12), date=None,
                                              action=types.MessageActionEmpty())
        for candidate in (official, login, system, protected, left, event(noforwards=True),
                          event(ttl_period=60), event(media=SimpleNamespace(ttl_seconds=5)),
                          event(fwd_from=SimpleNamespace(from_id=types.PeerUser(777000)))):
            self.assertIsNone(await b.prepare(c, candidate, False, {42, 42777, 777000}))
            candidate.get_sender.assert_not_awaited()
        c.assert_not_awaited()

    async def assert_reminder(self, incoming, expected, favorites=(), owner=100):
        """Capture the exact request at the HTTP boundary and all delivery events."""
        self.events.clear()
        out = b.WeCom(http_result({"errcode": 0}), HOOK)
        await b.forward(client(), out, incoming, False, favorites, owner)
        incoming.get_sender.assert_not_awaited()
        out.http.post.assert_called_once()
        req = out.http.post.call_args
        self.assertEqual(req.args, (HOOK,))
        self.assertEqual(set(req.kwargs), {"json", "allow_redirects", "ssl", "timeout"})
        self.assertFalse(req.kwargs["allow_redirects"])
        self.assertEqual(req.kwargs["json"], {"msgtype": "text", "text": {"content": expected}})
        self.assertEqual(self.events, [dict(event="delivery", ok=True, message="已向企业微信发送提醒。")])

    async def test_fixed_templates_and_no_nickname_lookup(self):
        person = types.User(42, first_name="hidden", username="SecretHandle", phone="13900001234")
        group = types.Chat(12, "SecretGroup", None, 1, None, 1)
        large = types.Channel(13, "SecretSupergroup", None, None, megagroup=True)
        for chat in (person, group, large):
            for media, body in ((None, "中🌙A" * 1200), (SimpleNamespace(name="secret.pdf"), ""),
                                (SimpleNamespace(photo="secret.jpg"), "private caption"),
                                (SimpleNamespace(video="secret.mov"), None)):
                with self.subTest(chat=type(chat).__name__, media=media):
                    forwarded = SimpleNamespace(from_id=types.PeerUser(123), from_name="SecretOrigin")
                    incoming = event(media=media, fwd_from=forwarded, post_author="PrivateSignature")
                    incoming.get_chat.return_value = chat
                    incoming.chat_id = b.utils.get_peer_id(chat)
                    incoming.get_sender.side_effect = AssertionError("Do not fetch a profile")
                    incoming.message.message = body
                    await self.assert_reminder(incoming, BELL)
                    await self.assert_reminder(incoming, BELL, {123})
                    await self.assert_reminder(incoming, STAR, {42})

    async def test_own_anonymous_and_channel_posts_always_ring(self):
        broadcast = event(post_author="SecretSignature")
        broadcast.get_chat.return_value = types.Channel(14, "SecretChannel", None, None, broadcast=True)
        saved = event()
        saved.get_chat.return_value = types.User(42, is_self=True, first_name="SecretAccount")
        own_group = event()
        own_group.get_chat.return_value = types.Chat(12, "SecretGroup", None, 1, None, 1)
        await self.assert_reminder(own_group, BELL, {42}, owner=42)
        mismatched = event()
        mismatched.get_chat.return_value = types.User(99, first_name="OtherPerson", contact=True)
        for incoming in (broadcast, event(post=True), saved, event(out=True), mismatched):
            await self.assert_reminder(incoming, BELL, {42})
        for sender_id in (-1000000000021, None, 0, True):
            anonymous = event()
            anonymous.sender_id = sender_id
            anonymous.get_chat.return_value = types.Channel(12, "SecretGroup", None, None, megagroup=True)
            await self.assert_reminder(anonymous, BELL, {1, 12, 21})

    async def test_favorites_do_not_bypass_mute_or_protection(self):
        c = client()
        c.return_value = types.PeerNotifySettings(mute_until=2**31 - 1)
        out = b.WeCom(http_result({"errcode": 0}), HOOK)
        await b.forward(c, out, event(), True, {42})
        await b.forward(c, out, event(ttl_period=2), False, {42})
        out.http.post.assert_not_called()
        self.assertEqual(self.events, [dict(event="skipped", reason="muted"),
                                       dict(event="skipped", reason="protected")])
        bare = event()
        del bare.message.message
        c.return_value = types.PeerNotifySettings(mute_until=0)
        self.assertEqual(await b.prepare(c, bare, True), BELL)
        self.assertEqual(await b.prepare(c, bare, True, {42}), STAR)
        bare.get_sender.assert_not_awaited()

    async def test_only_two_exact_templates_reach_the_chat_webhook(self):
        out = b.WeCom(http_result({"errcode": 0}), HOOK)
        for text in ("free text", "Telegram", STAR + "!", BELL.replace(" ", "  "),
                     BELL + "\n", "⭐️ 你有一条新消息", b.TEST_REMINDER):
            with self.assertRaises(b.Problem) as problem:
                await out.send(text)
            self.assertEqual(problem.exception.reason, "format")
            self.assertNotIn(text, str(problem.exception))
        out.http.post.assert_not_called()
        await b.check_reminder_privacy()
        self.assertEqual(self.events, [])

    async def test_favorite_ids_validation_and_replacement(self):
        self.assertEqual(b.RunState({}).favorites, set())
        self.assertEqual(b.favorite_ids([8, 8, 2**63 - 1]), {8, 2**63 - 1})
        self.assertEqual(len(b.favorite_ids(list(range(1, 2001)))), 2000)
        for values in (None, {}, "42", 9, [1.5], ["42"], [False], [-1], [0], [2**63], [9] * 2001):
            with self.assertRaises(b.Problem):
                b.RunState({"favorite_ids": values})
        state = b.RunState({"favorite_ids": [24]})
        for values, expected in (([45], {45}), ([], set()), ([25], {25}), ([1, False], set())):
            reader = asyncio.StreamReader()
            reader.feed_data(json.dumps(dict(cmd="set_favorites", favorite_ids=values)).encode() + b"\n")
            reader.feed_eof()
            await b.control(reader, None, state)
            self.assertEqual(state.favorites, expected)
        self.assertEqual(self.events, [])

    async def test_standalone_contacts_only_personal_members_and_sanitized_names(self):
        c = client()
        normal = types.User(50, first_name="小林", last_name="Li", username="secret", phone="13900001234")
        candidates = [normal, normal, PROFILE, types.User(53, bot=True), types.User(54, deleted=True),
                      types.User(55, is_self=True), types.User(56, first_name="NotInList"),
                      types.UserEmpty(57), types.User(58, first_name="阿" * 70)]
        hidden = ("A\nB", "X\u202eY", "a\u2028b", "https://example.com", "t.me/secret",
                  "秘密。com", "@secret", "＋８６ １３９-００００-１２３４", " ", None, "1.1.1.1")
        candidates.extend(types.User(i, first_name=name, username="hidden", phone="13900001234")
                          for i, name in enumerate(hidden, 100))
        entries = [types.Contact(user.id, False) for user in candidates if user.id != 56]
        c.return_value = types.contacts.Contacts(entries, len(entries), candidates)
        with patch.object(b, "make_client", return_value=c), \
             patch.object(b.aiohttp, "ClientSession", side_effect=AssertionError):
            await b.perform(dict(cmd="contacts", request_id=4, expected_user_id=42), None)
        c.get_me.assert_awaited_once()
        c.disconnect.assert_awaited_once()
        c.add_event_handler.assert_not_called()
        c.assert_awaited_once()
        self.assertIsInstance(c.await_args.args[0], b.functions.contacts.GetContactsRequest)
        self.assertEqual(c.await_args.args[0].hash, 0)
        items = [dict(id=50, name="小林 Li"), dict(id=58, name="阿" * 64)]
        items += [dict(id=i, name="联系人") for i in range(100, 100 + len(hidden))]
        self.assertEqual(self.events, [dict(event="contacts", user_id=42, request_id=4, items=items, done=True)])

    async def test_contacts_exact_batches_and_empty_result(self):
        for count in (0, 1, 48, 49, 96, 97):
            self.events.clear()
            c = client()
            users = [types.User(i, first_name="Name", contact=True) for i in range(101, 101+count)]
            entries = [types.Contact(user.id, False) for user in users]
            c.return_value = types.contacts.Contacts(entries, count, users)
            await b.send_contacts(c, 42, 5)
            self.assertEqual(len(self.events), max(1, (count+47)//48))
            self.assertEqual([row["id"] for batch in self.events for row in batch["items"]],
                             [u.id for u in users])
            for index, batch in enumerate(self.events):
                self.assertLessEqual(len(batch["items"]), 48)
                self.assertEqual(batch["done"], index == len(self.events)-1)
                self.assertEqual((batch["request_id"], batch["user_id"]), (5, 42))

    async def test_contact_errors_no_webhook_and_no_wrong_account(self):
        for uid in (None, False, 0, "42", 11):
            c = client()
            with patch.object(b, "make_client", return_value=c):
                await b.perform(dict(cmd="contacts", request_id=1, expected_user_id=uid), None)
            c.assert_not_awaited()
            c.add_event_handler.assert_not_called()
            self.assertEqual(self.events.pop(), {"event": "contacts_error", "request_id": 1})
        for error in (OSError("secret"), asyncio.TimeoutError(), types.contacts.ContactsNotModified()):
            c = client()
            if isinstance(error, Exception):
                c.side_effect = error
            else:
                c.return_value = error
            await b.send_contacts(c, PROFILE.id, 3)
            self.assertEqual(self.events.pop(), {"event": "contacts_error", "request_id": 3})
        with self.assertRaises(b.Problem):
            await b.perform(dict(cmd="contacts", request_id=True, expected_user_id=42), None)
        cconfig = dict(cmd="contacts", api_id=1, api_hash="a"*32, expected_user_id=42, session="invalid")
        with self.assertRaises(b.Problem):
            b.make_client(cconfig)
        self.assertEqual(self.events, [])

    async def test_live_controls_share_connection_and_do_not_defer_stop(self):
        c, http, reader = client(), http_result({"errcode": 0}), asyncio.StreamReader()
        c.get_me.return_value = types.User(100, is_self=True)
        online, loading = asyncio.Event(), asyncio.Event()

        async def idle():
            online.set()
            await asyncio.Future()

        async def fetch(request):
            self.assertIsInstance(request, b.functions.contacts.GetContactsRequest)
            loading.set()
            await asyncio.Future()

        c.run_until_disconnected.side_effect = idle
        c.side_effect = fetch
        session = AsyncMock()
        session.__aenter__.return_value = http

        def write(**data):
            reader.feed_data(json.dumps(data).encode() + b"\n")

        with patch.object(b, "make_client", return_value=c) as make, \
             patch.object(b.aiohttp, "ClientSession", return_value=session):
            write(cmd="run", webhook=HOOK, expected_user_id=100, filter_muted=False, favorite_ids=[42])
            task = asyncio.create_task(b.serve(reader))
            await asyncio.wait_for(online.wait(), 2)
            handler = c.add_event_handler.call_args.args[0]
            await handler(event())
            write(cmd="set_favorites", favorite_ids=[])
            write(cmd="contacts", request_id=12)
            await asyncio.wait_for(loading.wait(), 2)
            await handler(event())
            write(cmd="contacts", request_id=13)
            write(cmd="set_favorites", favorite_ids=[42])
            await asyncio.sleep(0)
            await handler(event())
            write(cmd="stop")
            await asyncio.wait_for(task, 2)
        make.assert_called_once()
        c.disconnect.assert_awaited_once()
        c.assert_awaited_once()
        self.assertEqual([r.kwargs["json"]["text"]["content"] for r in http.post.call_args_list],
                         [STAR, BELL, STAR])
        self.assertEqual([e for e in self.events if e["event"] == "contacts_error"],
                         [dict(event="contacts_error", request_id=i) for i in (13, 12)])

    async def test_contact_failure_and_update_survive_reconnect(self):
        a, bclient = client(), client()
        for current in (a, bclient):
            current.get_me.return_value = types.User(100, is_self=True)
        ids = b.RunState({"favorite_ids": [8]})
        http = http_result({"errcode": 0})
        out = b.WeCom(http, HOOK)

        async def first():
            a.side_effect = OSError("secret")
            ids.request_contacts(19)
            await ids.pending
            reader = asyncio.StreamReader()
            reader.feed_data(b'{"cmd":"set_favorites","favorite_ids":[42]}\n')
            reader.feed_eof()
            await b.control(reader, None, ids)
            raise ConnectionError

        async def second():
            self.assertIs(ids.client, bclient)
            await bclient.add_event_handler.call_args.args[0](event())
            bclient.return_value = types.contacts.Contacts([], 0, [])
            ids.request_contacts(20)
            await ids.pending
            raise errors.SessionRevokedError(None)

        a.run_until_disconnected.side_effect = first
        bclient.run_until_disconnected.side_effect = second
        with patch.object(b, "make_client", side_effect=[a, bclient]), \
             patch.object(asyncio, "sleep", new_callable=AsyncMock):
            with self.assertRaises(b.Problem) as result:
                await b.supervise(dict(cmd="run", expected_user_id=100, filter_muted=False), None, out, ids)
        self.assertEqual(result.exception.code, "auth")
        self.assertIn(dict(event="contacts_error", request_id=19), self.events)
        self.assertIn(dict(event="contacts", request_id=20, user_id=100, items=[], done=True), self.events)
        self.assertNotIn("secret", json.dumps(self.events))
        self.assertIsNone(ids.client)
        http.post.assert_called_once()
        self.assertEqual(http.post.call_args.kwargs["json"]["text"]["content"], STAR)

    async def test_webhook_validation_error_and_timeout(self):
        self.assertEqual(b.webhook_url(HOOK), HOOK)
        for bad in (None, HOOK.replace("https:", "http:"), HOOK.split("=")[0] + "=",
                    HOOK.replace("qq.com", "qq.com.evil"), HOOK + "&field=x", HOOK + "#frag"):
            with self.assertRaises(b.Problem):
                b.webhook_url(bad)
        for status, result in [(200, {"errcode": 93000, "errmsg": "private"}),
                               (302, {"errcode": 0}), (200, {}), (200, {"errcode": False})]:
            out = b.WeCom(http_result(result, status), HOOK)
            await b.forward(client(), out, event(), False)
            self.assertFalse(self.events[-1]["ok"])
        out = b.WeCom(http_result({}), HOOK)
        out.http.post.side_effect = asyncio.TimeoutError("private")
        await b.forward(client(), out, event(), False)
        out.http.post.assert_called_once()
        self.assertFalse(self.events[-1]["ok"])
        self.assertNotIn("private", json.dumps(self.events))

    async def test_diagnostics_distinguish_skip_failure_and_rejection_without_retries(self):
        c = client()
        c.return_value = types.PeerNotifySettings(mute_until=2**31 - 1)
        out = b.WeCom(http_result({"errcode": 0}), HOOK)
        await b.forward(c, out, event(), True)
        await b.forward(c, out, event(noforwards=True), False)
        unknown = event()
        unknown.get_input_chat.return_value = None
        await b.forward(c, out, unknown, True)
        self.assertEqual(self.events, [dict(event="skipped", reason=r)
                                       for r in ("muted", "protected", "unavailable")])
        c.side_effect = OSError("private")
        await b.forward(c, out, event(), True)
        self.assertEqual(self.events[-1]["reason"], "notify")
        out.http.post.assert_not_called()
        outgoing = event(out=True)
        outgoing.message.message = "private" * 500
        out = b.WeCom(http_result({"errcode": 45009, "errmsg": "private"}), HOOK)
        await b.forward(c, out, outgoing, False)
        out.http.post.assert_called_once()
        self.assertEqual(self.events[-1]["sent"], 0)
        self.assertEqual(self.events[-1]["reason"], "rate")
        self.assertEqual(self.events[-1]["number"], 45009)
        for secret in ("private", "Test User", HOOK, "Chat"):
            self.assertNotIn(secret, json.dumps(self.events))

    async def test_diagnostics_redact_errors(self):
        for status, code, reason, number in [(403, 0, "http", 403), (200, 93000, "rejected", 93000),
                                               (200, 45009, "rate", 45009), (200, "x", "response", None)]:
            out = b.WeCom(http_result({"errcode": code, "errmsg": HOOK}, status), HOOK)
            await b.forward(client(), out, event(), False)
            self.assertEqual((self.events[-1]["reason"], self.events[-1].get("number")), (reason, number))
        for failure, reason in [(asyncio.TimeoutError, "timeout"), (OSError, "wecomNetwork"),
                                (b.ssl.SSLError, "tls"), (ValueError, "response")]:
            out.http.post.side_effect = failure(HOOK)
            await b.forward(client(), out, event(), False)
            self.assertEqual(self.events[-1]["reason"], reason)
        self.assertNotIn(HOOK, json.dumps(self.events))

    async def test_explicit_webhook_test_without_telegram(self):
        http = http_result({"errcode": 0})
        context = AsyncMock()
        context.__aenter__.return_value = http
        with patch.object(b.aiohttp, "ClientSession", return_value=context), \
             patch.object(b, "make_client", side_effect=AssertionError):
            await b.perform(dict(cmd="test", webhook=HOOK), None)
        http.post.assert_called_once()
        self.assertEqual(http.post.call_args.kwargs["json"],
                         {"msgtype": "text", "text": {"content": "✅ 消息桥连接成功\n消息提醒服务已就绪。"}})
        self.assertEqual(self.events, [{"event": "tested"}])

    async def test_fixed_alerts_send_once_without_telegram_or_counters(self):
        http = http_result({"errcode": 0})
        context = AsyncMock()
        context.__aenter__.return_value = http
        expected = {
            "down": (30, "⚠️ 消息桥连接中断\n已断开 30 秒，正在尝试重新连接。"),
            "up": (48, "✅ 消息桥已恢复\n本次中断 48 秒，消息提醒已恢复。"),
            "summary": (3661, "✅ 消息桥已恢复\n此前中断 1 小时 1 分钟 1 秒，消息提醒已恢复。"),
            "auth": (0, "⚠️ 登录状态异常\n请打开消息桥重新登录。"),
            "flood": (0, "⚠️ 消息提醒暂时受限\n请稍后再试。"),
            "service": (0, "⚠️ 消息提醒服务异常\n请打开消息桥检查运行状态。"),
        }
        with patch.object(b.aiohttp, "ClientSession", return_value=context), \
             patch.object(b, "make_client", side_effect=AssertionError):
            for kind, (duration, expected_text) in expected.items():
                http.post.reset_mock()
                packet = dict(cmd="alert", kind=kind, duration=duration, switched=False, auto=True, webhook=HOOK)
                if kind in ("up", "summary"):
                    packet.update(ms=216, switched=True)
                await b.perform(packet, None)
                http.post.assert_called_once()
                self.assertEqual(http.post.call_args.args, (HOOK,))
                kwargs = http.post.call_args.kwargs
                self.assertFalse(kwargs["allow_redirects"])
                self.assertEqual(kwargs["json"], {"msgtype": "text", "text": {"content": expected_text}})
                self.assertNotIn("telegram", expected_text.casefold())
        self.assertEqual(b.alert_text(dict(kind="down", duration=45, switched=False, auto=False)),
                         "⚠️ 消息桥连接中断\n已断开 45 秒，正在尝试重新连接。")
        self.assertEqual(self.events, [{"event": "alerted"}] * 6)

    async def test_alert_rejects_freeform_and_invalid_fields_before_http(self):
        valid = dict(cmd="alert", kind="up", duration=1, switched=False, auto=False, webhook=HOOK)
        self.assertNotIn("毫秒", b.alert_text(dict(valid, ms=None)))
        with patch.object(b.aiohttp, "ClientSession", side_effect=AssertionError):
            for invalid in (dict(kind="private"), dict(text="private"), dict(session="private"),
                            dict(duration=-1), dict(duration=False), dict(duration="private"),
                            dict(ms=True), dict(ms=-1), dict(ms="private"), dict(ms=99999999),
                            dict(auto=1), dict(switched="true"), dict(webhook="https://example.org")):
                with self.assertRaises(b.Problem) as problem:
                    await b.perform(dict(valid, **invalid), None)
                self.assertNotIn("private", str(problem.exception))
        self.assertEqual(self.events, [])

    async def test_alert_failure_does_not_count_as_delivery_or_repeat_post(self):
        http = http_result({"errcode": 45009, "errmsg": HOOK})
        context = AsyncMock()
        context.__aenter__.return_value = http
        with patch.object(b.aiohttp, "ClientSession", return_value=context):
            with self.assertRaises(b.Problem) as problem:
                await b.perform(dict(cmd="alert", kind="down", webhook=HOOK, duration=2,
                                     switched=False, auto=True), None)
        http.post.assert_called_once()
        self.assertEqual(problem.exception.code, "webhook")
        self.assertEqual(problem.exception.diagnostic(), dict(reason="rate", number=45009))
        self.assertNotIn(HOOK, str(problem.exception))
        self.assertEqual(self.events, [])

    async def test_retry_then_online_and_revoked(self):
        transient, online, revoked = client(), client(), client()
        transient.connect.side_effect = OSError("private")
        online.run_until_disconnected.side_effect = ConnectionResetError("private")
        revoked.get_me.return_value = None
        with patch.object(b, "make_client", side_effect=[transient, online, revoked]), \
             patch.object(asyncio, "sleep", new_callable=AsyncMock) as sleep:
            with self.assertRaises(b.Problem) as result:
                await b.supervise({"cmd": "run", "expected_user_id": 42}, None, None)
        self.assertEqual(result.exception.code, "auth")
        self.assertIs(type(self.events[1]["ms"]), int)
        self.assertGreaterEqual(self.events[1].pop("ms"), 0)
        self.assertEqual(self.events, [dict(event="retry", seconds=3, reason="network"),
                                       dict(event="online", name="Test User", user_id=42),
                                       dict(event="retry", seconds=6, reason="network")])
        self.assertEqual(sleep.await_count, 2)
        for c in (transient, online, revoked):
            c.disconnect.assert_awaited_once()
            c.qr_login.assert_not_awaited()
        online.add_event_handler.assert_called_once()

    async def test_retry_reasons_do_not_mistake_rpc_and_flood_for_proxy_outages(self):
        proxy = dict(proxy_type="socks5", addr="127.0.0.1", port=7890)
        for route, failure, reason, seconds in (
                (None, asyncio.TimeoutError(), "network", 3),
                (proxy, ConnectionError("private"), "proxy", 3),
                (proxy, b.ProxyError("private"), "proxy", 3),
                (proxy, errors.FloodWaitError(None, capture=40), "flood", 41),
                (proxy, errors.FloodPremiumWaitError(None, capture=10), "flood", 11),
                (proxy, errors.RPCError(None, "private"), "rpc", 3),
                (None, errors.ServerError(None, "private"), "rpc", 3),
                (proxy, errors.AuthKeyNotFound(), "auth", 3)):
            self.events.clear()
            with patch.object(b, "telegram", side_effect=[failure, None]) as operation, \
                 patch.object(asyncio, "sleep", new_callable=AsyncMock) as sleep:
                await b.supervise({"cmd": "run", "proxy": route}, None, None)
            self.assertEqual(operation.await_count, 2)
            sleep.assert_awaited_once_with(seconds)
            self.assertEqual(self.events, [dict(event="retry", reason=reason, seconds=seconds)])

    async def test_revocation_stops_and_transient_auth_preserves_session(self):
        for failure, code in [(errors.SessionRevokedError(None), "auth"),
                              (errors.AuthKeyDuplicatedError(None), "auth"),
                              (errors.AuthKeyNotFound(), "network")]:
            with patch.object(b, "telegram", side_effect=failure):
                with self.assertRaises(b.Problem) as result:
                    await b.supervise({"cmd": "logout"}, None, None)
            self.assertEqual(result.exception.code, code)
        self.assertEqual(self.events, [])

    async def test_initial_latency_and_shared_startup_budget(self):
        c = client()
        clock = Mock(side_effect=[100, 109, 109.125])
        with patch.object(b, "make_client", return_value=c), \
             patch.object(b, "time", SimpleNamespace(monotonic=clock)), \
             patch.object(asyncio, "wait_for", wraps=asyncio.wait_for) as waits, \
             patch.object(b, "listen", new_callable=AsyncMock) as listen:
            await b.telegram({"cmd": "run"}, None, None)
        self.assertEqual([call.args[1] for call in waits.await_args_list], [12, 3, 2])
        listen.assert_awaited_once()
        self.assertEqual(listen.await_args.args[:5], (c, None, True, PROFILE, 125))
        self.assertEqual(listen.await_args.args[5].favorites, frozenset())

    async def test_heartbeat_latency_cadence_and_timeout(self):
        c = client()

        async def idle():
            await asyncio.Future()

        c.run_until_disconnected.side_effect = idle
        c.side_effect = [object(), asyncio.TimeoutError()]
        intervals = []

        async def tick(tasks, timeout):
            intervals.append(timeout)
            await asyncio.sleep(0)
            return set(), tasks

        clock = Mock(side_effect=[0, 0, 10, 10.25, 10.25, 20])
        with patch.object(asyncio, "wait", tick), \
             patch.object(b, "time", SimpleNamespace(monotonic=clock)), \
             patch.object(asyncio, "wait_for", wraps=asyncio.wait_for) as waits:
            with self.assertRaises(asyncio.TimeoutError):
                await b.listen(c, None, True, PROFILE, 125)
        self.assertEqual(intervals, [10, 9.75])
        self.assertEqual([call.args[1] for call in waits.await_args_list], [8, 8])
        self.assertEqual(self.events, [dict(event="online", name="Test User", user_id=42, ms=125),
                                       dict(event="heartbeat", ms=250)])
        self.assertIsInstance(c.await_args.args[0], b.functions.updates.GetStateRequest)


if __name__ == "__main__":
    unittest.main()
