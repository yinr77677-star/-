"""One-shot, local-only Clash Verge control worker for the Flutter desktop app.

Only snapshot, test and select operations are exposed. No generic HTTP or IPC
endpoint, subscription, secret or path is accepted over the process pipe.
"""
from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
import ctypes
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import socket
import stat
import struct
import sys
from urllib.parse import quote

APP_ID = "io.github.clash-verge-rev.clash-verge-rev"
BLOCKED = {
    "", "direct", "reject", "rejectdrop", "pass", "compatible", "dns", "global",
    "selector", "relay", "fallback", "urltest", "loadbalance", "smart",
}
MAX_RESPONSE = 16 * 1024 * 1024


class Changed(Exception):
    """User or policy changed the selection. Never roll it back."""


class Unavailable(Exception):
    """Controller is absent, not trusted, or not serving this port in rule mode."""


def _require(condition):
    if not condition:
        raise Unavailable()


def _data_root():
    if sys.platform == "darwin":
        return Path.home() / "Library/Application Support" / APP_ID
    if sys.platform == "win32":
        return Path(os.environ["APPDATA"]) / APP_ID
    if sys.platform.startswith("linux"):
        return Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share") / APP_ID
    raise Unavailable()


def _setting(lines, key):
    # Only look at the controller setting, never parse the rest of the profile.
    for _ in range(2048):
        line = lines.readline(4097)
        if not line:
            break
        if len(line) > 4096:
            while line and not line.endswith(b"\n"):
                line = lines.readline(4097)
            continue
        if line.startswith(key):
            value = line[len(key):].strip().decode()
            if value.startswith('"'):
                return json.loads(value)
            return value.strip("'")
    raise Unavailable()


def _pipe_name(name):
    _require(isinstance(name, str) and re.fullmatch(
        r"\\\\\.\\pipe\\verge-mihomo(?:-[A-Za-z0-9_-]{1,120})?", name, re.I))
    return name


def _trusted_binary(binary):
    # Restrict service and sidecar installations to administrator-owned locations.
    executable = Path(binary).resolve(strict=True)
    allowed = ("verge-mihomo.exe", "verge-mihomo-alpha.exe", "verge-mihomo-beta.exe")
    if executable.name.lower() not in allowed:
        return False
    roots = [os.environ.get(key) for key in ("ProgramFiles", "ProgramFiles(x86)")]
    return any(root and executable.is_relative_to(Path(root).resolve()) for root in roots)


@contextmanager
def _windows_pipe(address):
    import msvcrt
    from ctypes import wintypes as w

    kernel = ctypes.WinDLL("kernel32", use_last_error=True)

    def function(name, result, *args):
        fn = getattr(kernel, name)
        fn.argtypes = args
        fn.restype = result
        return fn

    create = function("CreateFileW", w.HANDLE, w.LPCWSTR, w.DWORD, w.DWORD,
                      w.LPVOID, w.DWORD, w.DWORD, w.HANDLE)
    server = function("GetNamedPipeServerProcessId", w.BOOL, w.HANDLE, w.LPDWORD)
    process = function("OpenProcess", w.HANDLE, w.DWORD, w.BOOL, w.DWORD)
    query = function("QueryFullProcessImageNameW", w.BOOL, w.HANDLE, w.DWORD,
                     w.LPWSTR, w.LPDWORD)
    close = function("CloseHandle", w.BOOL, w.HANDLE)
    # OPEN_EXISTING, SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION. The
    # endpoint must not be able to impersonate the desktop client.
    handle = create(_pipe_name(address), 0xC0000000, 0, None, 3, 0x00110000, None)
    _require(handle and handle != w.HANDLE(-1).value)
    try:
        pid = w.DWORD()
        _require(server(handle, ctypes.byref(pid)))
        proc = process(0x1000, False, pid.value)  # PROCESS_QUERY_LIMITED_INFORMATION
        _require(proc)
        try:
            path = ctypes.create_unicode_buffer(32768)
            length = w.DWORD(len(path))
            _require(query(proc, 0, path, ctypes.byref(length)) and _trusted_binary(path.value))
        finally:
            close(proc)
        fd = msvcrt.open_osfhandle(handle, os.O_RDWR | os.O_BINARY)
        handle = None  # Ownership transferred to the descriptor.
        with os.fdopen(fd, "r+b", buffering=0) as stream:
            yield stream
    finally:
        if handle:
            close(handle)


def _peer_uid(sock):
    if sys.platform == "darwin":
        uid, gid = ctypes.c_uint(), ctypes.c_uint()
        getpeereid = ctypes.CDLL(None).getpeereid
        getpeereid.argtypes = [ctypes.c_int, ctypes.c_void_p, ctypes.c_void_p]
        getpeereid.restype = ctypes.c_int
        _require(getpeereid(sock.fileno(), ctypes.byref(uid), ctypes.byref(gid)) == 0)
        return uid.value
    peer = sock.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, struct.calcsize("iII"))
    return struct.unpack("iII", peer)[1]


def _unix_path(name, root):
    path = Path(name)
    _require(path.is_absolute() and ".." not in path.parts)
    _require(re.fullmatch(r"[\w.-]*verge[\w.-]*\.sock", path.name, re.I))
    status = path.lstat()
    _require(stat.S_ISSOCK(status.st_mode) and status.st_uid in (0, os.getuid()))
    parent = path.parent.resolve(strict=True)
    directory = parent.stat()
    temp = Path("/tmp").resolve()
    if parent == temp:
        _require(directory.st_uid == 0 and directory.st_mode & stat.S_ISVTX)
    else:
        allowed = {root.resolve(), Path("/run") / "user" / str(os.getuid())}
        if os.environ.get("TMPDIR"):
            allowed.add(Path(os.environ["TMPDIR"]).resolve())
        if os.environ.get("XDG_RUNTIME_DIR"):
            allowed.add(Path(os.environ["XDG_RUNTIME_DIR"]).resolve())
        _require(parent in allowed and directory.st_uid in (os.getuid(), 0)
                 and directory.st_mode & 0o022 == 0)
    return str(parent / path.name)


def _address():
    root = _data_root()
    _require(root.is_absolute() and not root.is_symlink())
    config = root / "clash-verge.yaml"
    if sys.platform == "win32":
        _require(not config.is_symlink() and config.is_file())
        with config.open("rb") as f:
            return _pipe_name(_setting(f, b"external-controller-pipe:"))
    directory = root.stat()
    _require(directory.st_uid == os.getuid() and directory.st_mode & 0o022 == 0)
    fd = os.open(config, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as f:
        status = os.fstat(fd)
        _require(stat.S_ISREG(status.st_mode) and status.st_uid == os.getuid()
                 and status.st_mode & 0o022 == 0)
        return _unix_path(_setting(f, b"external-controller-unix:"), root)


@contextmanager
def _channel(address, timeout):
    if sys.platform == "win32":
        with _windows_pipe(address) as stream:
            yield stream
        return
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
        sock.settimeout(timeout)
        sock.connect(address)
        _require(_peer_uid(sock) in (0, os.getuid()))
        with sock.makefile("rwb", buffering=0) as stream:
            yield stream


class _StreamSocket:
    """Use the standard HTTP parser over an already authenticated local stream."""
    def __init__(self, stream):
        self.stream = stream

    def makefile(self, mode):
        import io
        return io.BufferedReader(self.stream)


class LocalTransport:
    def __init__(self):
        self.address = _address()

    def __call__(self, path, selection=None):
        headers = ["Host: localhost", "Connection: close"]
        body = b""
        method = "GET"
        if selection is not None:
            body = json.dumps({"name": selection}, ensure_ascii=False).encode()
            method = "PUT"
            headers.extend(("Content-Type: application/json", f"Content-Length: {len(body)}"))
        headers.insert(0, f"{method} {path} HTTP/1.0")
        request = ("\r\n".join(headers) + "\r\n\r\n").encode("ascii") + body
        # The parent also imposes a hard timeout, including on synchronous Win32 I/O.
        with _channel(self.address, 5.5 if "/delay?" in path else 3) as stream:
            while request:
                count = stream.write(request)
                _require(count)
                request = request[count:]
            with http.client.HTTPResponse(_StreamSocket(stream)) as response:
                response.begin()
                _require(response.status == 200 or (selection is not None and response.status == 204))
                if selection is not None:
                    return {}
                raw = response.read(MAX_RESPONSE + 1)
                _require(len(raw) <= MAX_RESPONSE)
                return json.loads(raw)


def _name(value):
    return (isinstance(value, str) and value not in ("", ".", "..")
            and len(value.encode()) <= 1024 and not re.search(r"[\x00-\x1f\x7f-\x9f]", value))


def _rank(node):
    if (not isinstance(node, dict) or node.get("alive") is False
            or node.get("all") is not None or node.get("now") is not None):
        return None
    kind = node.get("type", "")
    if not isinstance(kind, str) or kind.lower().replace("-", "") in BLOCKED:
        return None
    history = node.get("history")
    if not history:
        return 65535
    if isinstance(history, list) and isinstance(history[-1], dict):
        ms = history[-1].get("delay")
        if type(ms) is int and 0 < ms < 65535:
            return ms
    return None


def _snapshot(request, port):
    config = request("/configs")
    _require(config["mode"].lower() == "rule" and config["mixed-port"] == port)
    last = request("/rules")["rules"][-1]
    group = last["proxy"]
    _require(last["type"].lower() == "match" and _name(group))
    proxies = request("/proxies")["proxies"]
    selector = proxies[group]
    selected, members = selector["now"], selector["all"]
    _require(selector["type"].lower() == "selector" and _name(selected)
             and isinstance(members, list) and all(isinstance(v, str) for v in members)
             and selected in members and len(members) <= 8192)
    ranks = {}
    for name in members:
        if name in (group, selected) or not _name(name):
            continue
        rank = _rank(proxies.get(name))
        if rank is not None:
            ranks[name] = rank
    # Ignore changing speed measurements. A different group, member list, or
    # controller endpoint invalidates an in-flight automatic selection.
    policy = [request.address, port, group, members]
    revision = hashlib.sha256(json.dumps(policy).encode()).hexdigest()
    return {"revision": revision, "selected": selected,
            "candidates": sorted(ranks, key=ranks.get)}, members, group


def _measure(request, name):
    path = "/proxies/" + quote(name, safe="") + "/delay?url=https%3A%2F%2Ftelegram.org%2F&timeout=4000"
    try:
        ms = request(path)["delay"]
        if type(ms) is int and 1 <= ms <= 4000:
            return name, ms
    except (Unavailable, OSError, ValueError, http.client.HTTPException, KeyError, TypeError):
        pass
    return None


def dispatch(command, request=None):
    port, op = command.get("port"), command.get("op")
    _require(type(port) is int and 1 <= port <= 65535 and op in ("snapshot", "test", "select"))
    request = request or LocalTransport()
    snapshot, members, group = _snapshot(request, port)
    if op == "snapshot":
        return snapshot
    if (command.get("revision") != snapshot["revision"]
            or command.get("selected") != snapshot["selected"]):
        raise Changed()
    if op == "test":
        names = command["names"]
        _require(isinstance(names, list) and 0 < len(names) <= 12 and all(map(_name, names)))
        batch = [name for name in dict.fromkeys(names) if name in snapshot["candidates"]]
        with ThreadPoolExecutor(max_workers=4) as pool:
            results = pool.map(lambda name: _measure(request, name), batch)
            return {"results": sorted(filter(None, results), key=lambda item: (item[1], item[0]))}
    target = command["target"]
    _require(_name(target) and target != snapshot["selected"] and target in members)
    _require(target in snapshot["candidates"] or command.get("restore") is True)
    # Read back the group and selection directly before writing. All requests
    # use the verified local endpoint. Reject even a concurrent policy change.
    last = request("/rules")["rules"][-1]
    if last["type"].lower() != "match" or last["proxy"] != group:
        raise Changed()
    current = request("/proxies")["proxies"][group]
    if (current["type"].lower() != "selector" or current["all"] != members
            or current["now"] != snapshot["selected"]):
        raise Changed()
    request("/proxies/" + quote(group, safe=""), target)
    actual, _, _ = _snapshot(request, port)
    if actual["revision"] != snapshot["revision"] or actual["selected"] != target:
        raise Changed()
    return actual


def main():
    try:
        line = sys.stdin.buffer.readline(65537)
        _require(line.endswith(b"\n") and len(line) <= 65536)
        packet = dispatch(json.loads(line))
        result = {"ok": True, **packet}
        payload = json.dumps(result, ensure_ascii=False).encode()
        _require(len(payload) <= 1024 * 1024)
    except Changed:
        payload = b'{"ok":false,"reason":"changed"}'
    except Exception:
        # No raw path, policy, endpoint, controller responses or exception text.
        payload = b'{"ok":false,"reason":"unavailable"}'
    sys.stdout.buffer.write(payload + b"\n")
    sys.stdout.buffer.flush()
    return 0


if __name__ == "__main__":
    sys.exit(main())
