#!/usr/bin/env python3
"""模擬 DVR：給 App Store 審查、截圖與自動測試用的假設備，只播放合成的插畫影像。

實作 DVR Viewer 用到的 NVMS-9000 網頁 API（HTTP XML）與 WebSocket 影像串流，
不含任何真實設備的程式或影像。協定見 docs/protocol-analysis.md §0。
只用 Python 標準函式庫（3.9 以上），macOS 與 Linux 都能執行。

用法：
  python3 demo_dvr.py --credentials local/credentials.json [--host 127.0.0.1] [--port 8080]

帳密檔不存在時會自動產生（隨機密碼，權限 600），不會印在畫面上。
"""
import argparse
import asyncio
import base64
import hashlib
import hmac
import json
import math
import os
import random
import re
import secrets
import signal
import struct
import sys
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path
from urllib.parse import parse_qs, unquote, urlsplit
from xml.etree import ElementTree
from xml.sax.saxutils import escape

FPS = 15                     # 與 make-scenes.swift 相同
LOOP_SECONDS = 24
FRAMES = FPS * LOOP_SECONDS
SCENES = ["大門", "停車場", "走廊", "倉庫", "庭院", "辦公室"]
# 測試用（見 README「測試選項」）：頻道數、沒接攝影機的頻道、即時影像的故障狀態。都不設定時就是一般的六個頻道
CHANNELS = [SCENES[i % 6] + (str(i // 6 + 1) if i >= 6 else "") for i in range(int(os.environ.get("DEMO_DVR_CHANNELS", "6")))]
EMPTY = {int(x) - 1 for x in os.environ.get("DEMO_DVR_EMPTY", "").split(",") if x}
FAULT_FILE = os.environ.get("DEMO_DVR_FAULT_FILE")


def fault():
    try:
        return Path(FAULT_FILE).read_text().strip() if FAULT_FILE else ""
    except OSError:
        return ""

SERIAL = "DEMO00000001"
TZ = timezone(timedelta(hours=8))   # 設備時區固定為台灣（回報給 App 的是 POSIX 字串 CST-8）
RECORD_DAYS = int(os.environ.get("DEMO_DVR_RECORD_DAYS", "7"))   # 保留最近幾天的錄影
FILETIME_EPOCH = 116_444_736_000_000_000

ERR_SESSION, ERR_LOGIN, ERR_LOCKED = 536870934, 536870947, 536870951
ERR_NO_PERMISSION, ERR_NOT_FOUND, ERR_PLAY_END, ERR_PARAM = 536870953, 536870923, 536870961, 536870943

MAX_BODY = 64 * 1024         # 單一請求／WebSocket 訊息上限
MAX_CONNECTIONS = 200
MAX_CONNECTIONS_PER_IP = 40
MAX_SESSIONS = 200
SESSION_IDLE = 30 * 60
LOGIN_FAILURES, LOGIN_LOCK = 8, 10 * 60   # 同一 IP 連續失敗幾次後鎖多久（正確帳號與其他帳號分開計）
PING_SECONDS = 3             # WebSocket ping 的間隔
PLAYBACK_WINDOW = 30         # 未回報的影像訊框達到這個數量就停送（流量控制）


def log(*a):
    print(datetime.now().strftime("%m-%d %H:%M:%S"), *a, flush=True)


# ---------------------------------------------------------------- 影像與聲音

class Clip:
    """一個場景的 24 秒循環影像"""

    def __init__(self, path, ch, width, height):
        self.ch, self.width, self.height, self.frames = ch, width, height, []
        data, i = path.read_bytes(), 0
        while i < len(data):
            n, key = struct.unpack_from("<IB", data, i)
            i += 5
            self.frames.append((bool(key), data[i:i + n]))
            i += n
        if len(self.frames) != FRAMES or any(k != (j % FPS == 0) for j, (k, _) in enumerate(self.frames)):
            raise ValueError(f"{path.name} 格式不符，請重新執行 make-scenes")


def alaw(v):
    """16 位元 PCM → G.711 A-law"""
    sign = 0x80 if v >= 0 else 0
    v = min(v if v >= 0 else -v - 1, 32767) >> 3
    if v < 32:
        out = v >> 1
    else:
        seg = v.bit_length() - 5
        out = (seg << 4) | ((v >> seg) & 15)
    return (out | sign) ^ 0x55


def make_audio():
    """24 秒合成環境音：輕微底噪加上每 6 秒一次的柔和鈴聲（8 kHz A-law）"""
    rng, out, low = random.Random(1), bytearray(), 0.0
    notes = [523.25, 659.25, 783.99, 659.25]
    for i in range(8000 * LOOP_SECONDS):
        low += (rng.uniform(-1, 1) - low) * 0.12
        t = i / 8000
        k = t % 6
        bell = math.sin(2 * math.pi * notes[int(t // 6)] * t) * math.exp(-k * 1.6) * min(k * 60, 1) * 4200
        out.append(alaw(int(low * 900 + bell)))
    return bytes(out)


def filetime(tick):
    """影像時間刻度（1/15 秒）→ FILETIME"""
    return FILETIME_EPOCH + tick * 10_000_000 // FPS


def shfl(kind, ch, key, ft, seq, ext, media):
    """組出 SHFL 媒體訊框；kind：2 即時、7 回放、6 聲音；ch：頻道（0 起算）"""
    h = bytearray(68)
    h[0:4] = b"SHFL"
    h[4], h[5], h[6], h[7] = 3, 1, kind, 1 if key else 0
    struct.pack_into("<I", h, 8, ch + 1)
    struct.pack_into("<IQI", h, 24, 68 + len(ext) + len(media) - 44, ft, seq & 0xFFFFFFFF)
    h[45] = len(ext)
    struct.pack_into("<IQQ", h, 48, len(media), ft, ft)
    return bytes(h) + ext + media


def video_frame(clip, tick, seq, live):
    key, data = clip.frames[tick % FRAMES]
    ext = struct.pack("<I4sHH", 0x100, b"H264", clip.width, clip.height) if key else b""
    return shfl(2 if live else 7, clip.ch, key, filetime(tick), seq, ext, data)


AUDIO_EXT = bytes([0, 1, 1, 0, 0x10, 0, 0x80, 0x3E]) + struct.pack("<I", 8000)


def audio_frame(audio, ch, tick, seq):
    """一個影像刻度長度的聲音"""
    a, b = tick * 8000 // FPS, (tick + 1) * 8000 // FPS
    n, i = b - a, a % len(audio)
    data = audio[i:i + n]
    if len(data) < n:
        data += audio[:n - len(data)]
    return shfl(6, ch, False, filetime(tick), seq, AUDIO_EXT, data)


# ---------------------------------------------------------------- 錄影資料

def channel_id(i):
    return "{%08X-0000-0000-0000-000000000000}" % (i + 1)


CHANNEL_INDEX = {channel_id(i).upper(): i for i in range(len(CHANNELS))}


def find_channel(s):
    return CHANNEL_INDEX.get((s or "").strip().upper())


def motion_events(ch, day):
    """某頻道某天的移動偵測區段（同一天每次查詢結果都相同）"""
    rng = random.Random(f"{ch}-{day.isoformat()}")
    out, t = [], rng.randint(6 * 3600, 7 * 3600)
    while t < 22 * 3600:
        n = rng.randint(20, 90)
        out.append((t, t + n))
        t += n + rng.randint(25 * 60, 110 * 60)
    return out


def segments(ch, day, now):
    """某天的錄影區段：全天排程錄影，移動偵測時段另列。回傳 [(類型, 開始, 結束)]"""
    first = (now - timedelta(days=RECORD_DAYS - 1)).date()
    if not first <= day <= now.date():
        return []
    base = datetime(day.year, day.month, day.day, tzinfo=TZ)
    limit = min(86399, int((now - base).total_seconds()))
    out, pos = [], 0
    for a, b in motion_events(ch, day) + [(86399, 86399)]:
        while pos < min(a, limit):    # 排程錄影每小時一段
            e = min(a, limit, (pos // 3600 + 1) * 3600)
            out.append(("SCHEDULE", pos, e))
            pos = e
        if a >= limit or a == b:
            break
        out.append(("MOTION", a, min(b, limit)))
        pos = b
    return [(k, base + timedelta(seconds=a), base + timedelta(seconds=b)) for k, a, b in out if b > a]


# ---------------------------------------------------------------- 伺服器

class Session:
    def __init__(self, token):
        self.token, self.seen = token, time.monotonic()


class Server:
    def __init__(self, cred, scenes):
        self.user, self.password = cred["user"], cred["password"]
        self.md5 = hashlib.md5(self.password.encode()).hexdigest().upper()
        self.main = [Clip(scenes / f"ch{i % 6 + 1}-main.dat", i, 1280, 720) for i in range(len(CHANNELS))]
        self.sub = [Clip(scenes / f"ch{i % 6 + 1}-sub.dat", i, 640, 360) for i in range(len(CHANNELS))]
        self.audio = make_audio()
        self.sessions, self.pending, self.failures, self.per_ip = {}, {}, {}, {}
        self.connections = 0

    # ---- 連線

    async def handle(self, reader, writer):
        ip = (writer.get_extra_info("peername") or ["?"])[0]
        if self.connections >= MAX_CONNECTIONS or self.per_ip.get(ip, 0) >= MAX_CONNECTIONS_PER_IP:
            writer.close()
            return
        self.connections += 1
        self.per_ip[ip] = self.per_ip.get(ip, 0) + 1
        try:
            while await self.request(reader, writer, ip):
                pass
        except (asyncio.TimeoutError, asyncio.IncompleteReadError, asyncio.LimitOverrunError, ConnectionError, ValueError):
            pass
        finally:
            self.connections -= 1
            self.per_ip[ip] -= 1
            if not self.per_ip[ip]:
                del self.per_ip[ip]
            writer.close()

    async def request(self, reader, writer, ip):
        """處理一個 HTTP 請求；回傳是否保持連線"""
        head = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), 60)
        lines = head.decode("latin-1").split("\r\n")
        method, target, _ = lines[0].split(" ", 2)
        headers = {}
        for line in lines[1:]:
            k, sep, v = line.partition(":")
            if sep:
                headers[k.strip().lower()] = v.strip()
        size = int(headers.get("content-length") or 0)
        if not 0 <= size <= MAX_BODY:
            await self.reply(writer, 413, b"")
            return False
        body = await asyncio.wait_for(reader.readexactly(size), 20) if size else b""
        url = urlsplit(target)
        path = unquote(url.path)

        if headers.get("upgrade", "").lower() == "websocket":
            if path == "/requestWebsocketConnection" and method == "GET":
                await self.websocket(reader, writer, headers, parse_qs(url.query).get("sessionID", [""])[0])
            else:
                await self.reply(writer, 404, b"")
            return False
        if method in ("GET", "HEAD"):
            # App 以這個檔案是否存在判斷韌體支援 WebSocket
            if path == "/js/lib/websocket.cmd.js":
                await self.reply(writer, 200, b"// DVR Viewer demo device\n", "application/javascript", method == "HEAD")
            elif path == "/":
                await self.reply(writer, 200, b"DVR Viewer demo device (simulated video only)\n", "text/plain", method == "HEAD")
            else:
                await self.reply(writer, 404, b"", head_only=method == "HEAD")
        elif method == "POST":
            xml = self.command(path.strip("/"), body, headers, ip)
            await self.reply(writer, 200, xml.encode(), "application/xml; charset=utf-8")
        else:
            await self.reply(writer, 405, b"")
            return False
        return headers.get("connection", "").lower() != "close"

    async def reply(self, writer, status, body, kind="text/plain", head_only=False):
        reason = {200: "OK", 404: "Not Found", 405: "Method Not Allowed", 413: "Payload Too Large"}[status]
        writer.write(f"HTTP/1.1 {status} {reason}\r\nContent-Type: {kind}\r\nContent-Length: {len(body)}\r\n"
                     "Cache-Control: no-store\r\n\r\n".encode() + (b"" if head_only else body))
        await asyncio.wait_for(writer.drain(), 20)

    # ---- XML 指令

    @staticmethod
    def ok(content="", attrs=""):
        return f'<?xml version="1.0" encoding="UTF-8"?><response version="1.0"><status>success</status><content{attrs}>{content}</content></response>'

    @staticmethod
    def fail(code, extra=""):
        return f'<?xml version="1.0" encoding="UTF-8"?><response version="1.0"><status>fail</status><errorCode>{code}</errorCode>{extra}</response>'

    def session(self, sid):
        s = self.sessions.get((sid or "").strip("{}"))
        if s and time.monotonic() - s.seen < SESSION_IDLE:
            s.seen = time.monotonic()
            return s
        return None

    def cleanup(self):
        now = time.monotonic()
        self.sessions = {k: s for k, s in self.sessions.items() if now - s.seen < SESSION_IDLE}
        self.pending = {k: p for k, p in self.pending.items() if now - p[2] < 60}
        self.failures = {k: f for k, f in self.failures.items() if now - f[1] < LOGIN_LOCK}

    def command(self, name, body, headers, ip):
        if b"<!DOCTYPE" in body or b"<!ENTITY" in body:   # 不接受實體宣告（避免展開攻擊）
            return self.fail(ERR_PARAM)
        try:
            root = ElementTree.fromstring(body) if body.strip() else ElementTree.Element("request")
        except ElementTree.ParseError:
            return self.fail(ERR_PARAM)
        m = re.search(r"sessionId=([^;]+)", headers.get("cookie", ""))
        sid = m.group(1) if m else ""
        if name == "reqLogin":
            self.cleanup()
            if len(self.pending) + len(self.sessions) >= MAX_SESSIONS:
                return self.fail(536870960)
            sid, token, nonce = secrets.token_hex(16), secrets.token_hex(16), secrets.token_hex(16)
            self.pending[sid] = (token, nonce, time.monotonic())
            return self.ok(f"<sessionId>{{{sid}}}</sessionId><token>{token}</token><nonce>{nonce}</nonce>")
        if name == "doLogin":
            return self.login(root, sid, ip)
        s = self.session(sid)
        if not s or not hmac.compare_digest(s.token, (root.findtext("token") or "")):
            return self.fail(ERR_SESSION)
        if name == "doLogout":
            self.sessions.pop(sid.strip("{}"), None)
            return self.ok()
        f = getattr(self, "q_" + name, None)
        return f(root) if f else self.fail(ERR_NOT_FOUND)

    def login(self, root, sid, ip):
        user, pw = root.findtext("content/userName") or "", root.findtext("content/password") or ""
        # 容器或反向代理後面，所有人看起來都是同一個 IP：亂猜其他帳號的失敗另外計，不會鎖到真正的使用者
        key = (ip, hmac.compare_digest(user.encode(), self.user.encode()))
        count, _ = self.failures.get(key, (0, 0))
        if count >= LOGIN_FAILURES:
            return self.fail(ERR_LOCKED, "<locked>true</locked>")
        p = self.pending.pop(sid.strip("{}"), None)
        if not p:
            return self.fail(ERR_SESSION)
        token, nonce, _ = p
        want = hashlib.sha1((self.md5 + nonce).encode()).hexdigest().upper()
        good = key[1] & hmac.compare_digest(pw.upper().encode(), want.encode())
        if not good:
            self.failures[key] = (count + 1, time.monotonic())
            log("登入失敗（帳號或密碼錯誤）")
            return self.fail(ERR_LOGIN, f"<ramainingNumber>{LOGIN_FAILURES - count - 1}</ramainingNumber>")
        self.failures.pop(key, None)
        self.sessions[sid.strip("{}")] = Session(token)
        log("登入成功")
        return self.ok(f"<sessionId>{{{sid.strip('{}')}}}</sessionId><userId>{{demo}}</userId><adminName>admin</adminName>")

    def q_querySystemCaps(self, _):
        return self.ok(f"<analogChlCount>0</analogChlCount><ipChlMaxCount>{len(CHANNELS)}</ipChlMaxCount>")

    def q_queryBasicCfg(self, _):
        return self.ok(f"<name>Demo DVR</name><productModel>Demo (Simulated)</productModel><softwareVersion>demo 1.0</softwareVersion><sn>{SERIAL}</sn>")

    def q_queryTimeCfg(self, _):
        return self.ok("<timezoneInfo><timeZone>CST-8</timeZone><daylightSwitch>false</daylightSwitch></timezoneInfo>")

    def q_queryNodeList(self, root):
        if root.find("condition/supportPtz") is not None:   # 模擬設備沒有雲台
            return self.ok()
        return self.ok("".join(f'<item id="{channel_id(i)}"><name>{escape(n)}</name><chlIndex>{i}</chlIndex><chlType>digital</chlType></item>'
                               for i, n in enumerate(CHANNELS)))

    def q_queryOnlineChlList(self, _):
        return self.ok("".join(f'<item id="{channel_id(i)}"/>' for i in range(len(CHANNELS))))

    def q_queryChlsExistRec(self, _):
        return self.ok("".join(f'<item id="{channel_id(i)}"/>' for i in range(len(CHANNELS)) if i not in EMPTY))

    def q_queryChlPresetList(self, _):
        return self.ok("<presets/>")

    def q_queryLog(self, _):   # 事件已由錄影區段提供
        return self.fail(ERR_NO_PERMISSION)

    def q_queryDatesExistRec(self, _):
        today = datetime.now(TZ).date()
        return self.ok("".join(f"<item>{today - timedelta(days=d)}</item>" for d in range(RECORD_DAYS - 1, -1, -1)))

    def q_queryChlRecLog(self, root):
        chl = root.find("condition/chl")
        ch = find_channel(chl.get("id") if chl is not None else "")
        try:
            a, b = (datetime.strptime((root.findtext(f"condition/{k}") or "").strip(), "%Y-%m-%d %H:%M:%S").replace(tzinfo=TZ)
                    for k in ("startTime", "endTime"))
        except ValueError:
            return self.fail(ERR_PARAM)
        if ch is None:
            return self.fail(ERR_NOT_FOUND)
        want = {e.text for e in root.findall("condition/recType/item")}
        now, items, day = datetime.now(TZ), [], max(a.date(), (datetime.now(TZ) - timedelta(days=RECORD_DAYS)).date())
        while day <= min(b.date(), now.date()):
            for kind, s, e in segments(ch, day, now):
                if e > a and s < b and (not want or kind in want):
                    items.append(f"<item><recType>{kind}</recType><startTime>{s:%Y-%m-%d %H:%M:%S}</startTime><endTime>{e:%Y-%m-%d %H:%M:%S}</endTime>"
                                 f"<size>{max(1, int((e - s).total_seconds() * 0.11))}</size></item>")
            day += timedelta(days=1)
        return self.ok(f"<recList>{''.join(items)}</recList>")

    # ---- WebSocket

    async def websocket(self, reader, writer, headers, sid):
        key = headers.get("sec-websocket-key", "")
        accept = base64.b64encode(hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
        writer.write(f"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: {accept}\r\n\r\n".encode())
        ws = WebSocket(self, reader, writer, sid)
        code = 0 if self.session(sid) else ERR_SESSION
        await ws.text("/device/create_connection#response", {"code": code})
        if code == 0:
            await ws.run()


class WebSocket:
    def __init__(self, server, reader, writer, sid):
        self.server, self.reader, self.writer, self.sid = server, reader, writer, sid
        self.tasks = {}      # task_id → Stream

    async def send(self, op, data):
        n = len(data)
        head = bytes([0x80 | op]) + (bytes([n]) if n < 126 else b"\x7e" + struct.pack(">H", n) if n < 65536 else b"\x7f" + struct.pack(">Q", n))
        self.writer.write(head + data)
        await asyncio.wait_for(self.writer.drain(), 30)

    async def text(self, url, data):
        await self.send(1, json.dumps({"url": url, "data": data}).encode())

    async def media(self, url, field, task, payload):
        j = json.dumps({"url": url, "data": {"task_id": task, field: f"0,{len(payload)}"}}).encode()
        await self.send(2, struct.pack("<II", 0, len(j)) + j + payload)

    async def receive(self):
        """回傳一則完整文字訊息；連線關閉時為 None"""
        buf = b""
        while True:
            # 即時畫面不會主動送訊息，所以不設讀取逾時；斷線由傳送端逾時發現
            a, b = await self.reader.readexactly(2)
            n = b & 0x7F
            if n == 126:
                n = struct.unpack(">H", await self.reader.readexactly(2))[0]
            elif n == 127:
                n = struct.unpack(">Q", await self.reader.readexactly(8))[0]
            if not b & 0x80 or n + len(buf) > MAX_BODY:
                return None
            mask = await self.reader.readexactly(4)
            data = bytes(c ^ mask[i & 3] for i, c in enumerate(await self.reader.readexactly(n)))
            op = a & 0x0F
            if op == 8:
                return None
            if op == 9:
                await self.send(10, data)
            elif op in (0, 1, 2):
                buf += data
                if a & 0x80:
                    return buf

    async def pings(self):
        """實體 DVR 會定期送 ping；App 不能把它當成連線結束"""
        try:
            while True:
                await asyncio.sleep(PING_SECONDS)
                await self.send(9, b"")
        except (asyncio.TimeoutError, ConnectionError):
            pass

    async def run(self):
        ping = asyncio.create_task(self.pings())
        try:
            while True:
                raw = await self.receive()
                if raw is None:
                    return
                try:
                    msg = json.loads(raw)
                    url, data = msg["url"], msg["data"]
                    task = str(data["task_id"])[:64]
                except (ValueError, KeyError, TypeError):
                    continue
                await self.dispatch(url, task, data)
        finally:
            ping.cancel()
            for s in self.tasks.values():
                s.job.cancel()

    async def dispatch(self, url, task, data):
        live, s = url.startswith("/device/preview/"), self.tasks.get(task)
        if url in ("/device/preview/open", "/device/playback/open"):
            ch, code = find_channel(str(data.get("channel_id"))), 0
            if not self.server.session(self.sid):
                code = ERR_SESSION
            elif ch is None:
                code = ERR_NOT_FOUND
            elif len(self.tasks) >= 4 or task in self.tasks:
                code = ERR_PARAM
            if not live and code == 0:
                try:
                    start, end = int(data["start_time"]), int(data["end_time"])
                except (KeyError, ValueError, TypeError):
                    code = ERR_PARAM
            await self.text(url + "#response", {"task_id": task, "code": code})
            if code:
                return
            main = data.get("stream_index") == (1 if live else 0)
            clip = (self.server.main if main else self.server.sub)[ch]
            s = self.tasks[task] = Live(self, task, clip, main) if live else Playback(self, task, clip, start, end)
            if live and main and ch in EMPTY:
                s.silent = True     # 沒接攝影機的頻道：主串流不送資料
            s.job = asyncio.ensure_future(self.guard(s))
        elif s is None:
            return
        elif url.endswith("/close") and "/audio/" not in url:
            s.job.cancel()
            del self.tasks[task]
        elif "/audio/" in url:
            s.sound = url.endswith("/open")
            await self.text(url + "#response", {"task_id": task, "code": 0})
        elif isinstance(s, Playback):
            s.control(url.rsplit("/", 1)[1], data)

    async def guard(self, s):
        try:
            await s.run()
        except (asyncio.TimeoutError, ConnectionError):
            self.writer.close()


class Live:
    def __init__(self, ws, task, clip, main):
        self.ws, self.task, self.clip, self.sound = ws, task, clip, False
        self.main, self.silent, self.fault = main, False, fault()

    async def run(self):
        tick = int(time.time()) * FPS       # 從最近的關鍵幀開始
        while True:
            wait = tick / FPS - time.time()
            if wait > 0:
                await asyncio.sleep(wait)
            if tick % FPS == 0:
                self.ws.server.session(self.ws.sid)   # 觀看中視為使用中
                if -wait > 3:                         # 對方網路太慢：跳到最近的關鍵幀
                    tick = int(time.time()) * FPS
            ms = tick * 1000 // FPS
            if tick % 5 == 0:
                self.fault = fault()
            if not (self.silent or self.fault == "silent" or (self.fault == "nomain" and self.main)):
                f = video_frame(self.clip, tick, ms, True)
                if self.fault == "audio":
                    f = audio_frame(self.ws.server.audio, self.clip.ch, tick, ms)
                elif self.fault == "garbage" and len(f) > 200:
                    f = f[:160] + os.urandom(len(f) - 160)
                await self.ws.media("/device/preview/data", "live_stream_data", self.task, f)
            if self.sound:
                await self.ws.media("/device/preview/data", "live_stream_data", self.task, audio_frame(self.ws.server.audio, self.clip.ch, tick, ms))
            tick += 1


class Playback:
    def __init__(self, ws, task, clip, start, end):
        self.ws, self.task, self.clip, self.sound = ws, task, clip, False
        oldest = datetime.now(TZ).replace(hour=0, minute=0, second=0, microsecond=0) - timedelta(days=RECORD_DAYS - 1)
        self.tick = max(start, int(oldest.timestamp())) * FPS
        self.end = end * FPS
        self.seq = self.acked = 0
        self.key_only, self.wake = False, asyncio.Event()

    def control(self, cmd, data):
        if cmd == "refresh_play_index":
            try:
                self.acked = min(max(self.acked, int(data["play_frame_index"])), self.seq)
            except (KeyError, ValueError, TypeError):
                return
        elif cmd in ("key_frame", "all_frame"):
            self.key_only = cmd == "key_frame"
            self.tick = -(-self.tick // FPS) * FPS    # 從下一個關鍵幀繼續
        elif cmd == "seek":
            try:
                t = datetime.strptime(str(data["frame_time"]).rsplit(":", 1)[0], "%Y-%m-%d %H:%M:%S").replace(tzinfo=timezone.utc)
            except (KeyError, ValueError):
                return
            self.tick, self.acked = int(t.timestamp()) * FPS, self.seq
        self.wake.set()

    async def run(self):
        url = "/device/playback/data"
        while self.tick < min(self.end, int(time.time()) * FPS):
            while self.seq - self.acked >= PLAYBACK_WINDOW:     # 等對方播放（暫停時會停在這裡）
                self.wake.clear()
                await self.wake.wait()
            tick, self.seq = self.tick, self.seq + 1
            self.tick += FPS if self.key_only else 1
            if self.seq % 100 == 1:
                self.ws.server.session(self.ws.sid)
            await self.ws.media(url, "playback_stream_data", self.task, video_frame(self.clip, tick, self.seq, False))
            if self.sound and not self.key_only:
                await self.ws.media(url, "playback_stream_data", self.task, audio_frame(self.ws.server.audio, self.clip.ch, tick, self.seq))
            await asyncio.sleep(0)
        await self.ws.text(url, {"task_id": self.task, "code": ERR_PLAY_END})


def load_credentials(path):
    if not path.exists():
        path.parent.mkdir(parents=True, exist_ok=True)
        alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789"   # 去掉容易看錯的字
        cred = {"user": "appreview", "password": "".join(secrets.choice(alphabet) for _ in range(14))}
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w") as f:
            json.dump(cred, f, indent=2)
        log(f"已產生帳密檔：{path}")
    return json.loads(path.read_text())


async def main():
    here = Path(__file__).resolve().parent
    p = argparse.ArgumentParser(description="DVR Viewer 模擬 DVR（合成影像）")
    p.add_argument("--host", default="127.0.0.1", help="監聽位址；要讓外面連入時用 0.0.0.0（預設只限本機）")
    p.add_argument("--port", type=int, default=8080)
    p.add_argument("--credentials", type=Path, default=here / "local/credentials.json")
    p.add_argument("--scenes", type=Path, default=here / "local/scenes")
    a = p.parse_args()
    if not (a.scenes / "ch1-main.dat").exists():
        sys.exit(f"找不到合成影像：{a.scenes}（請先執行 make-scenes，見 README.md）")
    s = Server(load_credentials(a.credentials), a.scenes)
    srv = await asyncio.start_server(s.handle, a.host, a.port, limit=32 * 1024)
    log(f"模擬 DVR 啟動：{a.host}:{a.port}，{len(CHANNELS)} 個頻道")
    stop = asyncio.Event()
    for sig in (signal.SIGINT, signal.SIGTERM):
        asyncio.get_running_loop().add_signal_handler(sig, stop.set)
    await stop.wait()
    srv.close()
    log("已停止")


if __name__ == "__main__":
    asyncio.run(main())
