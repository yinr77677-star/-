"""All endpoint settings, responses and switches are local in-memory fixtures."""
import contextlib
import io
import json
import threading
import time
import unittest
from unittest.mock import patch

import proxy_control as pc


class Controller:
    address = "local-mock"

    def __init__(self):
        self.mode = "rule"
        self.rule = "Match"
        self.group = "组 A/1"
        self.selected = "自动"
        self.group_type = "Selector"
        self.nodes = {
            "自动": {"type": "URLTest", "all": ["快"]},
            "直连": {"type": "Direct"},
            "阻断": {"type": "Reject-Drop"},
            "离线": {"type": "Vless", "alive": False},
            "已失效": {"type": "Vless", "history": [{"delay": 0}]},
            "分组": {"type": "Other", "all": ["快"]},
            "未知": {"type": "Shadowsocks"},
            "慢": {"type": "Vmess", "history": [{"delay": 85}]},
            "快": {"type": "Trojan", "history": [{"delay": 200}, {"delay": 30}]},
            "bad\r\nname": {"type": "Trojan"},
        }
        self.writes = []
        self.tests = []
        self.concurrent = 0
        self.peak = 0
        self.lock = threading.Lock()
        self.change_at = None
        self.reads = 0

    def __call__(self, path, selection=None):
        if selection is not None:
            if path != "/proxies/%E7%BB%84%20A%2F1":
                raise AssertionError("unescaped group path")
            self.writes.append(selection)
            self.selected = selection
            return {}
        if path == "/configs":
            return {"mixed-port": 17890, "mode": self.mode}
        if path == "/rules":
            return {"rules": [{"proxy": self.group, "type": self.rule}]}
        if path == "/proxies":
            self.reads += 1
            if self.reads == self.change_at:
                self.selected = "手动选择"
            group = {"type": self.group_type, "all": [*self.nodes, "快", "手动选择"],
                     "now": self.selected}
            return {"proxies": {self.group: group, **self.nodes}}
        if not path.endswith("/delay?url=https%3A%2F%2Ftelegram.org%2F&timeout=4000"):
            raise AssertionError("unexpected HTTP endpoint")
        with self.lock:
            self.concurrent += 1
            self.peak = max(self.concurrent, self.peak)
            self.tests.append(path)
            index = len(self.tests)
        try:
            time.sleep(0.005)
            if index == 1:
                raise OSError()
            return {"delay": 0 if index == 2 else 100 - index}
        finally:
            with self.lock:
                self.concurrent -= 1


class LocalGuardTests(unittest.TestCase):
    def setUp(self):
        self.client = Controller()

    def call(self, op="snapshot", state=None, **args):
        command = {"port": 17890, "op": op, **args}
        if state:
            command.update(selected=state["selected"], revision=state["revision"])
        return pc.dispatch(command, self.client)

    def test_rank_select_confirm_and_rollback_nested_original(self):
        first = self.call()
        self.assertEqual(first["candidates"], ["快", "慢", "未知"])
        self.assertEqual(set(first), {"selected", "candidates", "revision"})
        second = self.call("select", first, target="快")
        self.assertEqual(second["selected"], "快")
        self.assertEqual(second["revision"], first["revision"])
        self.call("select", second, target="自动", restore=True)
        self.assertEqual(self.client.writes, ["快", "自动"])

    def test_read_only_on_wrong_mode_or_invalid_member(self):
        state = self.call()
        for args in [{"port": 0}, {"port": 7890}, {"port": True}]:
            with self.assertRaises(pc.Unavailable):
                self.call(**args)
        for key, bad in [("mode", "global"), ("rule", "Domain"), ("group_type", "URLTest")]:
            saved = getattr(self.client, key)
            setattr(self.client, key, bad)
            with self.assertRaises(pc.Unavailable):
                self.call()
            setattr(self.client, key, saved)
        for name in ["直连", "阻断", "离线", "自动", "分组", "missing", "..", "bad\r\nname"]:
            with self.assertRaises(pc.Unavailable):
                self.call("select", state, target=name)
        self.assertEqual(self.client.writes, [])

    def test_manual_change_before_or_after_write_never_overwritten(self):
        state = self.call()
        self.client.change_at = 3  # immediately before PUT
        with self.assertRaises(pc.Changed):
            self.call("select", state, target="快")
        self.assertEqual(self.client.writes, [])
        self.client.selected = state["selected"]
        self.client.change_at = 6  # immediately after PUT
        with self.assertRaises(pc.Changed):
            self.call("select", state, target="快")
        self.assertEqual(self.client.writes, ["快"])
        self.assertEqual(self.client.selected, "手动选择")

    def test_group_members_or_endpoint_changed(self):
        state = self.call()
        self.client.address = "another-mock"
        with self.assertRaises(pc.Changed):
            self.call("select", state, target="快")
        state = self.call()
        self.client.nodes["新节点"] = {"type": "Vmess"}
        with self.assertRaises(pc.Changed):
            self.call("select", state, target="快")
        self.assertEqual(self.client.writes, [])

    def test_delay_batch_has_limits_and_escaped_names(self):
        names = [f"A +#{i}" for i in range(12)]
        self.client.nodes.update({name: {"type": "Vmess"} for name in names})
        state = self.call()
        with self.assertRaises(pc.Unavailable):
            self.call("test", state, names=names + ["直连"])
        result = self.call("test", state, names=names)["results"]
        self.assertEqual(len(result), 10)
        self.assertEqual(result, sorted(result, key=lambda pair: pair[1]))
        self.assertEqual(len(self.client.tests), 12)
        self.assertEqual(self.client.peak, 4)
        self.assertIn("/A%20%2B%230/delay?", self.client.tests[0])
        self.assertEqual(self.client.writes, [])

    def test_pipe_allowlist_and_top_level_setting_only(self):
        expected = r"\\.\pipe\verge-mihomo-sidecar-release-abc"
        lines = io.BytesIO(b"  external-controller-pipe: nested\n"
                           b"external-controller-pipe: " + expected.encode() + b"\n")
        self.assertEqual(pc._pipe_name(pc._setting(lines, b"external-controller-pipe:")), expected)
        for invalid in [r"\\host\pipe\verge-mihomo", r"\\.\pipe\untrusted", expected + r"\path"]:
            with self.assertRaises(pc.Unavailable):
                pc._pipe_name(invalid)

    def test_local_transport_parses_framing_without_tcp(self):
        class Stream(io.BytesIO):
            def write(self, data):
                self.request = data
                return len(data)

        for status, expected in [(200, {}), (403, None)]:
            stream = Stream(f"HTTP/1.0 {status} Result\r\nContent-Length: 2\r\n\r\n{{}}".encode())
            with patch.object(pc, "_address", return_value="mock"), \
                    patch.object(pc, "_channel", return_value=contextlib.nullcontext(stream)):
                if expected is None:
                    with self.assertRaises(pc.Unavailable):
                        pc.LocalTransport()("/configs")
                else:
                    self.assertEqual(pc.LocalTransport()("/configs"), expected)
                self.assertIn(b"GET /configs HTTP/1.0\r\n", stream.request)

    def test_untrusted_requests_cannot_supply_raw_paths_or_leak_errors(self):
        with patch.object(pc, "LocalTransport") as transport:
            with self.assertRaises(pc.Unavailable):
                pc.dispatch({"op": "/configs", "port": 17890})
            transport.assert_not_called()
        with patch.object(pc.sys, "stdin") as input_, patch.object(pc.sys, "stdout") as output:
            input_.buffer.readline.return_value = b'{"op":"private-value"}\n'
            output.buffer = io.BytesIO()
            self.assertEqual(pc.main(), 0)
            self.assertEqual(json.loads(output.buffer.getvalue()), {"ok": False, "reason": "unavailable"})
