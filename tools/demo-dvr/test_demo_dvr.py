"""模擬 DVR 的測試（用假的影像資料，不需要先產生場景）：python3 -B tools/demo-dvr/test_demo_dvr.py"""
import asyncio
import base64
import hashlib
import json
import os
import struct
import sys
import tempfile
import unittest
from datetime import datetime, timedelta
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import demo_dvr as d  # noqa: E402

CRED = {"user": "tester", "password": "test-only"}


def request(inner="", token=""):
    return f'<request version="1.0"><token>{token}</token>{inner}</request>'


class DemoDVRTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        for i in range(len(d.CHANNELS)):
            for q in ("main", "sub"):
                data = b"".join(struct.pack("<IB", 8, j % d.FPS == 0) + b"\0\0\0\1" + struct.pack("<I", j) for j in range(d.FRAMES))
                Path(self.tmp.name, f"ch{i + 1}-{q}.dat").write_bytes(data)
        self.server = d.Server(CRED, Path(self.tmp.name))
        self.srv = await asyncio.start_server(self.server.handle, "127.0.0.1", 0)
        self.port = self.srv.sockets[0].getsockname()[1]

    async def asyncTearDown(self):
        self.srv.close()
        self.tmp.cleanup()

    async def http(self, name, body="", sid="", raw=None):
        r, w = await asyncio.open_connection("127.0.0.1", self.port)
        b = body.encode()
        w.write(raw or f"POST /{name} HTTP/1.1\r\nCookie: sessionId={sid}\r\nContent-Length: {len(b)}\r\nConnection: close\r\n\r\n".encode() + b)
        out = await asyncio.wait_for(r.read(), 5)
        w.close()
        return out.decode()

    async def login(self, password=CRED["password"], user=CRED["user"]):
        x = d.ElementTree.fromstring((await self.http("reqLogin", request())).split("\r\n\r\n")[1])
        sid, token, nonce = (x.findtext(f"content/{k}") for k in ("sessionId", "token", "nonce"))
        md5 = hashlib.md5(password.encode()).hexdigest().upper()
        pw = hashlib.sha1((md5 + nonce).encode()).hexdigest().upper()
        out = await self.http("doLogin", request(f"<content><userName>{user}</userName><password>{pw}</password></content>", token), sid.strip("{}"))
        return sid.strip("{}"), token, out

    async def test_login_and_session(self):
        self.assertIn(str(d.ERR_SESSION), await self.http("queryNodeList", request()))
        sid, token, out = await self.login()
        self.assertIn("success", out)
        self.assertIn("停車場", await self.http("queryNodeList", request(token=token), sid))
        self.assertIn(str(d.ERR_SESSION), await self.http("queryNodeList", request(token="x"), sid))   # token 不符
        await self.http("doLogout", request(token=token), sid)
        self.assertIn(str(d.ERR_SESSION), await self.http("queryNodeList", request(token=token), sid))

    async def test_lockout_after_wrong_passwords(self):
        for _ in range(d.LOGIN_FAILURES):
            self.assertIn(str(d.ERR_LOGIN), (await self.login("wrong"))[2])
        self.assertIn(str(d.ERR_LOCKED), (await self.login())[2])   # 鎖定期間連正確密碼也不接受

    async def test_guessing_other_users_does_not_lock_the_real_one(self):
        for i in range(d.LOGIN_FAILURES):
            self.assertIn(str(d.ERR_LOGIN), (await self.login("wrong", f"admin{i}"))[2])
        self.assertIn(str(d.ERR_LOCKED), (await self.login("wrong", "root"))[2])
        self.assertIn("success", (await self.login())[2])

    async def test_malformed_requests_do_not_stop_server(self):
        self.assertIn("413", await self.http("", raw=b"POST /x HTTP/1.1\r\nContent-Length: 99999999\r\n\r\n"))
        for raw in (b"\r\n\r\n", b"GET\r\n\r\n", b"POST /x HTTP/1.1\r\nContent-Length: -5\r\n\r\n", b"POST /x HTTP/1.1\r\nContent-Length: a\r\n\r\n"):
            await self.http("", raw=raw)
        for body in ("<a", '<!DOCTYPE a [<!ENTITY b "c">]><a>&b;</a>', "\x00\xff"):
            self.assertIn(str(d.ERR_PARAM), await self.http("reqLogin", body))
        for path in ("/../demo_dvr.py", "/local/credentials.json", "/%2e%2e/etc/passwd"):
            self.assertIn("404", await self.http("", raw=f"GET {path} HTTP/1.1\r\nConnection: close\r\n\r\n".encode()))
        self.assertIn("success", (await self.login())[2])

    async def ws(self, sid):
        r, w = await asyncio.open_connection("127.0.0.1", self.port)
        w.write(f"GET /requestWebsocketConnection?sessionID={sid} HTTP/1.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                f"Sec-WebSocket-Key: {base64.b64encode(os.urandom(16)).decode()}\r\n\r\n".encode())
        await r.readuntil(b"\r\n\r\n")
        return r, w

    @staticmethod
    async def recv(r, timeout=3):
        a, n = await asyncio.wait_for(r.readexactly(2), timeout)
        if n == 126:
            n = struct.unpack(">H", await r.readexactly(2))[0]
        data = await r.readexactly(n)
        return json.loads(data) if a & 15 == 1 else data

    @staticmethod
    def send(w, url, **data):
        b, m = json.dumps({"url": url, "data": data}).encode(), b"abcd"
        w.write(b"\x81" + b"\xfe" + struct.pack(">H", len(b)) + m + bytes(c ^ m[i & 3] for i, c in enumerate(b)))

    async def test_websocket_rejects_bad_session(self):
        r, _ = await self.ws("nope")
        self.assertEqual((await self.recv(r))["data"]["code"], d.ERR_SESSION)

    async def test_playback_flow_control_and_end(self):
        sid, _, _ = await self.login()
        r, w = await self.ws(sid)
        self.assertEqual((await self.recv(r))["data"]["code"], 0)
        start = int((datetime.now(d.TZ) - timedelta(days=1)).timestamp())
        self.send(w, "/device/playback/open", task_id="t", channel_id=d.channel_id(1), start_time=start, end_time=start + 4, stream_index=0)
        self.assertEqual((await self.recv(r))["data"]["code"], 0)
        seqs = []
        for want in (d.PLAYBACK_WINDOW, 4 * d.FPS):
            while len(seqs) < want:
                m = await self.recv(r)
                p = m[8 + struct.unpack_from("<I", m, 4)[0]:]
                self.assertEqual(p[:4], b"SHFL")
                self.assertEqual(struct.unpack_from("<I", p, 8)[0], 2)      # 頻道 2
                seqs.append(struct.unpack_from("<I", p, 36)[0])
                if len(seqs) == 1:
                    self.assertEqual(p[7], 1)                               # 從關鍵幀開始
                    self.assertEqual(struct.unpack_from("<Q", p, 28)[0], d.filetime(start * d.FPS))
            if want == d.PLAYBACK_WINDOW:                                   # 沒有回報就停送
                with self.assertRaises(asyncio.TimeoutError):
                    await self.recv(r, 0.3)
                self.send(w, "/device/playback/refresh_play_index", task_id="t", play_frame_index=want)
        self.assertEqual(seqs, list(range(1, 4 * d.FPS + 1)))
        self.send(w, "/device/playback/refresh_play_index", task_id="t", play_frame_index=60)
        self.assertEqual((await self.recv(r))["data"]["code"], d.ERR_PLAY_END)

    async def test_recording_segments_are_continuous(self):
        now = datetime.now(d.TZ)
        for ch in range(len(d.CHANNELS)):
            s = d.segments(ch, (now - timedelta(days=1)).date(), now)
            self.assertTrue(all(a[2] == b[1] for a, b in zip(s, s[1:])))
            self.assertGreaterEqual(sum(k == "MOTION" for k, _, _ in s), 5)
        self.assertEqual(d.segments(0, (now - timedelta(days=30)).date(), now), [])
        self.assertTrue(all(e <= now for _, _, e in d.segments(0, now.date(), now)))


if __name__ == "__main__":
    unittest.main()
