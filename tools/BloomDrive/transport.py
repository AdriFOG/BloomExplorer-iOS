"""BloomDrive v1 PC-side transport. No driver install or automatic network listener.

The phone is the TLS client and filesystem authority. Windows is the RPC client
after pairing. This module never walks or opens a user's shared file paths.
"""
from __future__ import annotations

import datetime as dt
import hmac
import ipaddress
import json
import os
import re
import secrets
import socket
import ssl
import struct
import tempfile
import threading
import time
import uuid
from dataclasses import dataclass
from pathlib import Path

MAX_HEADER = 256 * 1024
MAX_CHUNK = 1024 * 1024
MAX_OFFSET = (1 << 63) - 1
PAIR_SECONDS = 120
IDLE_SECONDS = 300
MAX_SESSION_SECONDS = 4 * 3600
PRIVATE = tuple(ipaddress.ip_network(x) for x in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"))
RESERVED = re.compile(r"^(?:CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])(?:\.|$)", re.I)
MUTATIONS = {"mkdir", "rename", "trash", "write_begin", "write_chunk", "write_commit", "write_abort"}
OPERATIONS = {"stat", "list", "read"} | MUTATIONS
ERRORS = {"not_found", "access_denied", "exists", "conflict", "invalid", "busy", "io", "no_space", "unsupported"}

class ProtocolError(Exception):
    pass

class RemoteError(Exception):
    def __init__(self, code: str):
        self.code = code
        super().__init__(code)

def private_ipv4(address: str) -> bool:
    try:
        ip = ipaddress.IPv4Address(address)
        return any(ip in network for network in PRIVATE)
    except ValueError:
        return False

def component(name: str) -> str:
    if (not isinstance(name, str) or not name or name in (".", "..") or
            len(name.encode("utf-16-le", errors="surrogatepass")) > 510 or
            name.endswith((" ", ".")) or
            any(c in '<>:"/\\|?*' or ord(c) < 32 or 0xd800 <= ord(c) <= 0xdfff for c in name) or
            RESERVED.match(name) or name.casefold().startswith((".nikaido", ".takopi", ".bloomdrive"))):
        raise ProtocolError("invalid component")
    return name

def path_parts(parts: list[str]) -> list[str]:
    if not isinstance(parts, list) or len(parts) > 64:
        raise ProtocolError("invalid path")
    out = [component(p) for p in parts]
    if sum(len(p.encode("utf-8")) for p in out) > 4096:
        raise ProtocolError("path too long")
    return out

def exact(conn, count: int) -> bytes:
    if not 0 <= count <= max(MAX_HEADER, MAX_CHUNK):
        raise ProtocolError("invalid frame length")
    buf = bytearray()
    while len(buf) < count:
        data = conn.recv(count - len(buf))
        if not data:
            raise EOFError("peer disconnected")
        buf.extend(data)
    return bytes(buf)

def _pairs(pairs):
    obj = {}
    for key, value in pairs:
        if key in obj:
            raise ProtocolError("duplicate field")
        obj[key] = value
    return obj

def _bad_constant(_):
    raise ProtocolError("nonfinite JSON number")

def send_frame(conn, header: dict, body: bytes = b""):
    if not isinstance(body, bytes) or len(body) > MAX_CHUNK or "body_size" in header:
        raise ProtocolError("invalid body")
    data = json.dumps(dict(header, body_size=len(body)), separators=(",", ":"),
                      ensure_ascii=False, allow_nan=False).encode()
    if not 1 <= len(data) <= MAX_HEADER:
        raise ProtocolError("metadata too large")
    conn.sendall(struct.pack(">I", len(data)) + data)
    if body:
        conn.sendall(body)

def recv_frame(conn) -> tuple[dict, bytes]:
    count = struct.unpack(">I", exact(conn, 4))[0]
    if not 1 <= count <= MAX_HEADER:
        raise ProtocolError("invalid metadata size")
    try:
        header = json.loads(exact(conn, count).decode("utf-8"), object_pairs_hook=_pairs,
                            parse_constant=_bad_constant)
    except (ValueError, UnicodeError, RecursionError) as exc:
        raise ProtocolError("invalid json") from exc
    if not isinstance(header, dict):
        raise ProtocolError("invalid header")
    size = header.pop("body_size", None)
    if type(size) is not int or not 0 <= size <= MAX_CHUNK:
        raise ProtocolError("invalid body size")
    return header, exact(conn, size)

def integer(value, maximum=MAX_OFFSET) -> int:
    if type(value) is not int or not 0 <= value <= maximum:
        raise ProtocolError("invalid integer")
    return value

def identifier(value: str) -> str:
    if not isinstance(value, str):
        raise ProtocolError("invalid ID")
    try:
        if str(uuid.UUID(value)) != value:
            raise ValueError
    except ValueError as exc:
        raise ProtocolError("invalid ID") from exc
    return value

@dataclass(frozen=True)
class Root:
    id: str
    label: str
    writable: bool

def parse_roots(message: dict, body: bytes) -> tuple[Root, ...]:
    if body or set(message) != {"version", "kind", "roots"} or type(message["version"]) is not int or message["version"] != 1 or message["kind"] != "hello":
        raise ProtocolError("invalid hello")
    if not isinstance(message["roots"], list) or not 1 <= len(message["roots"]) <= 32:
        raise ProtocolError("invalid roots")
    roots = []
    for item in message["roots"]:
        if not isinstance(item, dict) or set(item) != {"id", "label", "writable"} or type(item["writable"]) is not bool:
            raise ProtocolError("invalid root")
        roots.append(Root(identifier(item["id"]), component(item["label"]), item["writable"]))
    if len({r.id for r in roots}) != len(roots) or len({r.label.casefold() for r in roots}) != len(roots):
        raise ProtocolError("duplicate roots")
    return tuple(roots)

def revision(value):
    if not isinstance(value, str) or not 1 <= len(value) <= 128:
        raise ProtocolError("invalid revision")
    return value

def listing_entry(item):
    if not isinstance(item, dict) or set(item) != {"name", "directory", "size", "modified_ms", "revision"}:
        raise ProtocolError("invalid entry")
    component(item["name"])
    if type(item["directory"]) is not bool:
        raise ProtocolError("invalid entry type")
    integer(item["size"])
    integer(item["modified_ms"])
    revision(item["revision"])
    if item["directory"] and item["size"] != 0:
        raise ProtocolError("invalid directory size")

def validate_result(op, args, result, data):
    if op == "list":
        if set(result) != {"entries", "next_cursor"} or not isinstance(result["entries"], list) or len(result["entries"]) > 512:
            raise ProtocolError("invalid listing")
        names = set()
        for item in result["entries"]:
            listing_entry(item)
            name = item["name"].casefold()
            if name in names:
                raise ProtocolError("case-colliding listing")
            names.add(name)
        if not isinstance(result["next_cursor"], str) or len(result["next_cursor"]) > 128:
            raise ProtocolError("invalid cursor")
    elif op == "stat":
        listing_entry(result)
    elif op == "read":
        if set(result) != {"revision", "eof"} or result["revision"] != args["revision"] or type(result["eof"]) is not bool:
            raise ProtocolError("invalid read reply")
        if len(data) != args["count"] and not result["eof"]:
            raise ProtocolError("short read")
    elif op == "write_begin":
        if set(result) != {"handle"}:
            raise ProtocolError("invalid handle reply")
        identifier(result["handle"])
    elif op == "write_chunk":
        if set(result) != {"accepted"}:
            raise ProtocolError("invalid chunk reply")
        integer(result["accepted"], MAX_CHUNK)
    elif op in {"write_commit", "rename", "mkdir"}:
        if set(result) != {"revision"}:
            raise ProtocolError("invalid mutation result")
        revision(result["revision"])
    elif result:
        raise ProtocolError("unexpected mutation result")

class Channel:
    """One serialized request at a time, with a hard deadline and fail-closed reply IDs."""
    def __init__(self, conn, roots: tuple[Root, ...]):
        self.conn = conn
        self.roots = {r.id: r for r in roots}
        self._lock = threading.Lock()
        self._id = 0
        self._closed = False
        self._last_activity = time.monotonic()
        self._deadline = self._last_activity + MAX_SESSION_SECONDS

    def close(self):
        self._closed = True
        try:
            self.conn.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        self.conn.close()

    def call(self, op: str, root: str, parts: list[str], args: dict | None = None,
             body: bytes = b"") -> tuple[dict, bytes]:
        if not isinstance(op, str) or not isinstance(root, str) or op not in OPERATIONS or root not in self.roots:
            raise ProtocolError("invalid operation or root")
        if op in MUTATIONS and not self.roots[root].writable:
            raise RemoteError("access_denied")
        parts = path_parts(parts)
        if not parts and op in {"read", "rename", "trash", "write_begin", "mkdir"}:
            raise ProtocolError("root cannot be modified")
        args = {} if args is None else args
        if not isinstance(args, dict):
            raise ProtocolError("invalid arguments")
        expected = {
            "list": {"cursor"}, "stat": set(), "read": {"offset", "count", "revision"},
            "mkdir": set(), "rename": {"destination", "revision"}, "trash": {"revision"},
            "write_begin": {"revision", "truncate"}, "write_chunk": {"handle", "offset"},
            "write_commit": {"handle", "length", "sha256"}, "write_abort": {"handle"}}
        if set(args) != expected[op]:
            raise ProtocolError("invalid argument fields")
        if "revision" in args and (not isinstance(args["revision"], str) or len(args["revision"]) > 128):
            raise ProtocolError("invalid revision")
        if op == "list" and (not isinstance(args["cursor"], str) or len(args["cursor"]) > 128):
            raise ProtocolError("invalid cursor")
        if "handle" in args:
            identifier(args["handle"])
        if op == "read":
            offset, size = integer(args["offset"]), integer(args["count"], MAX_CHUNK)
            if size == 0 or offset > MAX_OFFSET - size:
                raise ProtocolError("invalid read range")
        if op == "write_chunk":
            offset = integer(args["offset"])
            if not isinstance(body, bytes) or not 0 < len(body) <= MAX_CHUNK or offset > MAX_OFFSET - len(body):
                raise ProtocolError("invalid write range")
        elif body:
            raise ProtocolError("unexpected body")
        if op == "rename":
            if not path_parts(args["destination"]):
                raise ProtocolError("cannot rename to root")
        if op == "write_begin" and type(args["truncate"]) is not bool:
            raise ProtocolError("invalid truncate flag")
        if op == "write_commit":
            integer(args["length"])
            if not isinstance(args["sha256"], str) or not re.fullmatch(r"[0-9a-f]{64}", args["sha256"]):
                raise ProtocolError("invalid digest")
        with self._lock:
            now = time.monotonic()
            if self._closed or now >= self._deadline or now - self._last_activity >= IDLE_SECONDS:
                self.close()
                raise EOFError("session closed")
            self._id += 1
            request_id = self._id
            try:
                self.conn.settimeout(30)
                send_frame(self.conn, {"version": 1, "id": request_id, "op": op, "root": root,
                                       "parts": parts, "args": args}, body)
                reply, data = recv_frame(self.conn)
                if (type(reply.get("version")) is not int or reply.get("version") != 1 or type(reply.get("id")) is not int or
                        reply["id"] != request_id or type(reply.get("ok")) is not bool):
                    raise ProtocolError("mismatched reply")
                if not reply["ok"]:
                    if set(reply) != {"version", "id", "ok", "error"} or data or reply["error"] not in ERRORS:
                        raise ProtocolError("invalid error")
                    raise RemoteError(reply["error"])
                if set(reply) != {"version", "id", "ok", "result"} or not isinstance(reply["result"], dict):
                    raise ProtocolError("invalid result")
                if (op == "read" and len(data) > args["count"]) or (op != "read" and data):
                    raise ProtocolError("invalid result body")
                validate_result(op, args, reply["result"], data)
                if op == "write_chunk" and reply["result"]["accepted"] != len(body):
                    raise ProtocolError("partial write")
                self._last_activity = time.monotonic()
                return reply["result"], data
            except RemoteError:
                self._last_activity = time.monotonic()
                raise
            except (OSError, EOFError, ProtocolError, TypeError, ValueError) as exc:
                self.close()
                raise ProtocolError("session failed") from exc

def ephemeral_identity():
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    key = ec.generate_private_key(ec.SECP256R1())
    name = x509.Name([x509.NameAttribute(x509.NameOID.COMMON_NAME, "BloomDrive")])
    now = dt.datetime.now(dt.timezone.utc)
    cert = (x509.CertificateBuilder().issuer_name(name).subject_name(name).public_key(key.public_key())
            .serial_number(x509.random_serial_number()).not_valid_before(now - dt.timedelta(minutes=1))
            .not_valid_after(now + dt.timedelta(hours=5)).sign(key, hashes.SHA256()))
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_3
    context.num_tickets = 0
    password = secrets.token_hex(32).encode()
    with tempfile.TemporaryDirectory(prefix="bloomdrive-cert-") as folder:
        pem = Path(folder) / "session.pem"
        pem.write_bytes(key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                         serialization.BestAvailableEncryption(password))
                        + cert.public_bytes(serialization.Encoding.PEM))
        context.load_cert_chain(pem, password=password)
    return context, cert.fingerprint(hashes.SHA256()).hex()

class Pairing:
    """Explicit, one-use LAN session. Caller owns close() and must never log QR."""
    def __init__(self, host: str):
        if not private_ipv4(host):
            raise ProtocolError("private IPv4 interface required")
        self.network = ipaddress.ip_network(host + "/24", strict=False)
        self.context, pin = ephemeral_identity()
        self.token = secrets.token_bytes(32)
        self.deadline = time.monotonic() + PAIR_SECONDS
        self.listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self._raw = None
        self.channel = None
        self.qr = ""
        try:
            self.listener.setsockopt(socket.IPPROTO_IP, socket.IP_TTL, 1)
            if os.name == "nt":
                self.listener.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
            self.listener.bind((host, 0))
            self.listener.listen(1)
            port = self.listener.getsockname()[1]
            self.qr = f"BLDR1:{host}:{port}:{pin}:{self.token.hex()}"
        except OSError:
            self.close()
            raise

    def accept(self) -> Channel:
        if not self.token or time.monotonic() >= self.deadline:
            self.close()
            raise ProtocolError("expired pairing")
        try:
            self.listener.settimeout(max(0.1, self.deadline - time.monotonic()))
            raw, (peer, _) = self.listener.accept()
            self._raw = raw
            self.listener.close()
            if not private_ipv4(peer) or ipaddress.ip_address(peer) not in self.network:
                raise ProtocolError("peer outside private subnet")
            raw.settimeout(8)
            conn = self.context.wrap_socket(raw, server_side=True)
            self._raw = conn
            if not hmac.compare_digest(exact(conn, 32), self.token) or time.monotonic() >= self.deadline:
                raise ProtocolError("pairing rejected")
            self.token = b""
            self.qr = ""
            conn.settimeout(30)
            header, body = recv_frame(conn)
            self.channel = Channel(conn, parse_roots(header, body))
            return self.channel
        except BaseException:
            self.close()
            raise

    def close(self):
        self.qr = ""
        self.token = b""
        self.listener.close()
        if self.channel:
            self.channel.close()
        elif self._raw:
            self._raw.close()
