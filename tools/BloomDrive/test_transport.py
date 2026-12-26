import hashlib
import json
import socket
import ssl
import struct
import threading
import unittest
import uuid

from transport import (Channel, Root, ProtocolError, RemoteError, MAX_HEADER, MAX_CHUNK,
                       component, path_parts, parse_roots, send_frame, recv_frame,
                       ephemeral_identity, private_ipv4, Pairing)

ROOT = str(uuid.uuid4())
HANDLE = str(uuid.uuid4())

def entry(name="example.txt"):
    return {"name": name, "directory": False, "size": 5, "modified_ms": 1, "revision": "r1"}

class ProtocolTests(unittest.TestCase):
    def setUp(self):
        self.client, self.peer = socket.socketpair()
        self.channel = Channel(self.client, (Root(ROOT, "Documents", True),))
        self.addCleanup(self.channel.close)
        self.addCleanup(self.peer.close)

    def run_reply(self, op, parts, args, result, data=b"", *, wrong_id=False, sent=b""):
        errors = []
        def worker():
            try:
                request, payload = recv_frame(self.peer)
                self.assertEqual(request["op"], op)
                self.assertEqual(request["parts"], parts)
                self.assertEqual(payload, sent)
                send_frame(self.peer, {"version": 1, "id": request["id"] + wrong_id,
                                      "ok": True, "result": result}, data)
            except BaseException as exc:
                errors.append(exc)
                self.peer.close()
        t = threading.Thread(target=worker)
        t.start()
        try:
            return self.channel.call(op, ROOT, parts, args, sent)
        finally:
            t.join(2)
            self.assertFalse(t.is_alive())
            if errors:
                raise errors[0]

    def test_list(self):
        result = {"entries": [entry()], "next_cursor": ""}
        self.assertEqual(self.run_reply("list", [], {"cursor": ""}, result), (result, b""))

    def test_read_binary(self):
        result = {"revision": "r1", "eof": True}
        self.assertEqual(self.run_reply("read", ["example.txt"],
                          {"offset": 0, "count": 5, "revision": "r1"}, result, b"hello")[1], b"hello")

    def test_write_chunk(self):
        result = {"accepted": 5}
        self.assertEqual(self.run_reply("write_chunk", ["example.txt"],
                         {"handle": HANDLE, "offset": 0}, result, sent=b"hello"), (result, b""))

    def test_readonly_blocks_mutation_without_network(self):
        self.channel.roots[ROOT] = Root(ROOT, "Documents", False)
        with self.assertRaises(RemoteError):
            self.channel.call("trash", ROOT, ["example.txt"], {"revision": "r1"})

    def test_no_root_delete(self):
        with self.assertRaises(ProtocolError):
            self.channel.call("trash", ROOT, [], {"revision": "r1"})

    def test_reject_traversal_and_internal_names(self):
        for x in ("..", ".", "a/b", "a\\b", "a:stream", "NUL.txt", "COM1", "a.", "a ", ".NikaidoTrash", ".TakopiVault", ".BloomDrive-tmp", "\x00"):
            with self.subTest(x=x), self.assertRaises(ProtocolError):
                component(x)
        self.assertEqual(path_parts(["Fotos", "niño % 100.png"]), ["Fotos", "niño % 100.png"])

    def test_wrong_reply_closes_connection(self):
        with self.assertRaises(ProtocolError):
            self.run_reply("stat", ["example.txt"], {}, entry(), wrong_id=True)
        with self.assertRaises(EOFError):
            self.channel.call("stat", ROOT, ["example.txt"])

    def test_case_collision_is_rejected(self):
        with self.assertRaises(ProtocolError):
            self.run_reply("list", [], {"cursor": ""}, {"entries": [entry("a.txt"), entry("A.TXT")], "next_cursor": ""})

    def test_short_read_without_eof_rejected(self):
        with self.assertRaises(ProtocolError):
            self.run_reply("read", ["example.txt"], {"offset": 0, "count": 5, "revision":"r1"}, {"revision":"r1","eof":False}, b"hi")

    def test_limits(self):
        for args in ({"offset": -1, "count": 1, "revision":"r1"}, {"offset": 0, "count": MAX_CHUNK+1, "revision":"r1"}):
            with self.assertRaises(ProtocolError):
                self.channel.call("read", ROOT, ["a.txt"], args)
        self.peer.sendall(struct.pack(">I", MAX_HEADER + 1))
        with self.assertRaises(ProtocolError):
            recv_frame(self.client)

    def test_duplicate_json_keys(self):
        b=b'{"body_size":0,"body_size":0}'
        self.peer.sendall(struct.pack(">I",len(b))+b)
        with self.assertRaises(ProtocolError):
            recv_frame(self.client)

    def test_hello_requires_unique_root_labels(self):
        hello = {"version":1,"kind":"hello","roots":[{"id":ROOT,"label":"Files","writable":False}]}
        self.assertEqual(parse_roots(hello,b"")[0], Root(ROOT,"Files",False))
        hello["roots"].append({"id":str(uuid.uuid4()),"label":"FILES","writable":True})
        with self.assertRaises(ProtocolError):
            parse_roots(hello,b"")

    def test_remote_read_only_error_retains_channel(self):
        def worker():
            req,_=recv_frame(self.peer)
            send_frame(self.peer,{"version":1,"id":req["id"],"ok":False,"error":"conflict"})
        t=threading.Thread(target=worker);t.start()
        with self.assertRaises(RemoteError) as ctx:
            self.channel.call("stat", ROOT, ["example.txt"])
        t.join(2)
        self.assertEqual(ctx.exception.code,"conflict")
        self.assertFalse(self.channel._closed)

    def test_no_public_pairing(self):
        for ip in ("8.8.8.8", "127.0.0.1", "0.0.0.0", "example.com"):
            self.assertFalse(private_ipv4(ip))
            with self.assertRaises(ProtocolError):
                Pairing(ip)

    def test_tls13_ephemeral_fingerprint(self):
        context, pin = ephemeral_identity()
        raw1, raw2 = socket.socketpair()
        errors=[]
        def server():
            try:
                with context.wrap_socket(raw1,server_side=True) as conn:
                    self.assertEqual(conn.version(),"TLSv1.3")
                    self.assertEqual(conn.recv(1),b"x")
            except BaseException as e:
                errors.append(e)
        t=threading.Thread(target=server);t.start()
        client_context=ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        client_context.check_hostname=False
        client_context.verify_mode=ssl.CERT_NONE
        client_context.minimum_version=ssl.TLSVersion.TLSv1_3
        with client_context.wrap_socket(raw2,server_hostname="BloomDrive") as conn:
            self.assertEqual(hashlib.sha256(conn.getpeercert(binary_form=True)).hexdigest(),pin)
            conn.sendall(b"x")
        t.join(2)
        self.assertFalse(errors)
        self.assertFalse(t.is_alive())

if __name__ == "__main__":
    unittest.main()
