import logging
import os
import threading
import time
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Literal

import httpx
from fastapi import FastAPI, HTTPException, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import FileResponse, PlainTextResponse
from pydantic import BaseModel, Field

from . import callback
from .client import Client
from .ledger import API
from .message import Assistant
from .session import Store

log = logging.getLogger("uvicorn.error")
ROOT = Path(__file__).parent
REQUIRED = ("CORP_ID", "KF_ID", "SECRET", "TOKEN", "AES_KEY", "STORE_KEY")


class Form(BaseModel):
    ticket: str = Field(min_length=43, max_length=43)
    action: Literal["code", "login", "register", "reset"]
    email: str = Field(max_length=254)
    name: str = Field(default="", max_length=20)
    password: str = Field(default="", max_length=128)
    code: str = Field(default="", max_length=6)
    reset: bool = False


class Worker:
    def __init__(self, store, wx, assistant, kfid):
        self.s, self.wx, self.bot, self.kfid = store, wx, assistant, kfid
        if not store.get("start"):
            store.put("start", int(time.time()), 10 * 365 * 86400)

    def pull(self):
        marker = self.s.get("event")
        if not marker:
            return
        key = "cursor:" + self.kfid
        for _ in range(20):
            cursor = self.s.get(key)
            result = self.wx.pull(
                marker["token"] if time.time() - marker["received"] < 540 else None,
                cursor,
            )
            for msg in result["msg_list"]:
                event = msg.get("event") or {}
                if (
                    msg.get("origin") == 4
                    and event.get("event_type") == "enter_session"
                    and event.get("open_kfid") == self.kfid
                    and event.get("welcome_code")
                    and msg.get("msgid")
                    and msg.get("send_time", 0)
                    >= max(self.s.get("start"), time.time() - 15)
                ):
                    self.s.enqueue(msg)
                if (
                    msg.get("origin") == 3
                    and msg.get("open_kfid") == self.kfid
                    and msg.get("external_userid")
                    and msg.get("msgid")
                    and msg.get("send_time", 0)
                    >= max(self.s.get("start"), time.time() - 1800)
                    and msg.get("msgtype") in ("text", "image", "voice")
                ):
                    self.s.enqueue(msg)
            self.s.put(key, result["next_cursor"], 365 * 86400)
            if not result["has_more"]:
                with self.s.lock:
                    if marker == self.s.get("event"):
                        self.s.put("event", None)
                return

    def process(self):
        job = self.s.next()
        if not job:
            return False
        mid, data, reply, tries = job
        msg = self.s.unpack(data)
        if msg["msgtype"] == "event":
            try:
                self.wx.welcome(msg["event"]["welcome_code"], mid[:32])
            finally:
                self.s.update(mid)
            return True
        if reply:
            answer = self.s.unpack(reply)
        else:
            try:
                answer = self.bot.handle(msg)
            except Exception as exc:  # noqa: BLE001 - isolate transport errors without logging credentials
                log.warning("Assistant request failed: %s", type(exc).__name__)
                answer = "暂时无法处理，请先查看最新账本，核对是否已保存后再重试。"
            if len(answer.encode()) > 2000:
                answer = (
                    answer.encode()[:1890].decode(errors="ignore")
                    + "\n内容较长，请到 APP 核对。"
                )
            self.s.update(mid, reply=answer)
        try:
            self.wx.send(msg["external_userid"], mid[:32], answer)
        except Exception as exc:  # noqa: BLE001 - isolate transport errors without logging credentials
            log.warning("WeCom send failed: %s", type(exc).__name__)
            self.s.update(mid, retry=tries + 1)
        else:
            self.s.update(mid)
        return True

    def loop(self, stop, pull):
        swept = 0
        while not stop.is_set():
            try:
                if pull:
                    if time.time() - swept > 30:
                        self.s.sweep()
                        swept = time.time()
                    self.pull()
                elif self.process():
                    continue
            except Exception as exc:  # noqa: BLE001 - isolate transport errors without logging credentials
                log.warning("WeCom queue failed: %s", type(exc).__name__)
                stop.wait(5)
            stop.wait(0.5)


def asr(raw):
    # Optional on-host Whisper-compatible service. Audio never goes to a public endpoint.
    result = (
        httpx.post(
            "http://127.0.0.1:24881/v1/audio/transcriptions",
            files={"file": ("voice.mp3", raw, "audio/mpeg")},
            data={"language": "zh", "model": "whisper-1"},
            timeout=45,
            trust_env=False,
        )
        .raise_for_status()
        .json()
    )
    if not result.get("text"):
        raise ValueError("没有听清，请重发或输入文字。")
    return result["text"]


def create_app(config=None, api=None, wx=None, run=True):
    cfg = (
        config
        if config is not None
        else {k: os.getenv("WX_" + k, "") for k in REQUIRED}
    )
    ready = all(cfg.get(k) for k in REQUIRED)
    can_verify = all(cfg.get(k) for k in ("TOKEN", "AES_KEY", "CORP_ID"))
    stop = threading.Event()
    worker = None
    if ready:
        path = Path(cfg.get("DB") or os.getenv("WX_DB", "runtime/wechat.sqlite"))
        path.parent.mkdir(parents=True, exist_ok=True)
        store = Store(path, cfg["STORE_KEY"])
        wx = wx or Client(cfg)
        bot = Assistant(
            store, api or API(), wx, asr if os.getenv("WX_LOCAL_ASR") == "1" else None
        )
        worker = Worker(store, wx, bot, cfg["KF_ID"])

    @asynccontextmanager
    async def lifespan(app):
        threads = []
        if worker and run:
            for role in (True, False):
                thread = threading.Thread(
                    target=worker.loop, args=(stop, role), daemon=True
                )
                thread.start()
                threads.append(thread)
        yield
        stop.set()
        for thread in threads:
            thread.join(2)

    app = FastAPI(lifespan=lifespan, docs_url=None, redoc_url=None, openapi_url=None)
    app.state.worker = worker

    @app.exception_handler(RequestValidationError)
    async def invalid(req, exc):
        return PlainTextResponse("请求格式有误", 422)

    @app.middleware("http")
    async def protect(req, call_next):
        if (
            not ready
            and req.url.path != "/health"
            and not (
                can_verify
                and req.method == "GET"
                and req.url.path == "/wechat/callback"
            )
        ):
            return PlainTextResponse("微信客服尚未启用", 503)
        res = await call_next(req)
        res.headers.update(
            {
                "Cache-Control": "no-store",
                "Referrer-Policy": "no-referrer",
                "Content-Security-Policy": "default-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'",
                "X-Content-Type-Options": "nosniff",
            }
        )
        return res

    @app.get("/health")
    def status():
        return {"configured": ready}

    @app.get("/wechat/callback")
    def check(msg_signature: str, timestamp: str, nonce: str, echostr: str):
        try:
            return PlainTextResponse(
                callback.decrypt(cfg, msg_signature, timestamp, nonce, echostr)
            )
        except Exception:  # noqa: BLE001 - isolate transport errors without logging credentials
            raise HTTPException(403, "回调无效") from None

    @app.post("/wechat/callback")
    async def receive(request: Request, msg_signature: str, timestamp: str, nonce: str):
        data = await request.body()
        if len(data) > 16384:
            raise HTTPException(413)
        try:
            token = callback.event(cfg, msg_signature, timestamp, nonce, data)
        except Exception:  # noqa: BLE001 - isolate transport errors without logging credentials
            raise HTTPException(403, "回调无效") from None
        if token:
            store.put("event", {"token": token, "received": time.time()}, 86400)
        return PlainTextResponse("success")

    @app.get("/wechat/bind")
    def page():
        return FileResponse(ROOT / "bind.html")

    @app.get("/wechat/bind.js")
    def script():
        return FileResponse(ROOT / "bind.js", media_type="application/javascript")

    @app.get("/wechat/bind.css")
    def css():
        return FileResponse(ROOT / "bind.css", media_type="text/css")

    @app.post("/wechat/account")
    def account(data: Form):
        try:
            return bot.binding.submit(data)
        except ValueError as exc:
            raise HTTPException(400, str(exc)) from None
        except Exception:  # noqa: BLE001 - isolate transport errors without logging credentials
            raise HTTPException(503, "服务繁忙，请稍后重试。") from None

    return app
