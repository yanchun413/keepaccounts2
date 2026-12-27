import base64
import hashlib
import os
import time
from datetime import datetime
from unittest.mock import Mock
from uuid import uuid4

import pytest
from cryptography.fernet import Fernet
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
from cryptography.hazmat.primitives.padding import PKCS7
from fastapi.testclient import TestClient

from backend import gateway, main
from wechat.ledger import API, CN
from wechat.main import create_app
from wechat.session import digest


@pytest.fixture
def env(tmp_path):
    cfg = {
        "TOKEN": "callbacksecret",
        "CORP_ID": "wwsample",
        "SECRET": "secret",
        "KF_ID": "wk01",
        "AES_KEY": base64.b64encode(os.urandom(32)).decode().rstrip("="),
        "STORE_KEY": Fernet.generate_key(),
        "DB": tmp_path / "wx.sqlite",
    }
    codes = {}
    wx = Mock()
    wx.media.return_value = b"\xff\xd8\xff"
    today = datetime.now(CN).date().isoformat()

    def parse(body):
        result = {
            "note": "咖啡",
            "amount": "15.00",
            "kind": "支出",
            "time": today + " 12:30",
            "category": "餐饮",
        }
        if body.images:
            return [result, {**result, "time": None}]
        if "多笔" in body.text:
            return [{**result, "time": None} for _ in range(6)]
        return [result]

    with TestClient(
        main.create_app(
            tmp_path / "cloud.sqlite", lambda email, code: codes.update({email: code})
        )
    ) as cloud:

        def identity(auth):
            return cloud.post("me", headers={"Authorization": auth}).json()

        with TestClient(
            gateway.create_app(tmp_path / "ai.sqlite", identity, parse)
        ) as ai:
            api = API()
            api.cloud.close()
            api.ai.close()
            api.cloud = cloud
            api.ai = ai
            cloud.base_url = "http://testserver/api/"
            ai.base_url = "http://testserver/api/"
            app = create_app(cfg, api, wx, False)
            with TestClient(app) as c:
                yield cfg, c, app.state.worker, codes


def text(bot, t, peer="alpha"):
    return bot.handle(
        {
            "open_kfid": "wk01",
            "external_userid": peer,
            "msgtype": "text",
            "text": {"content": t},
        }
    )


def bind(env, name="alpha"):
    _, c, w, inbox = env
    ticket = text(w.bot, "绑定", name).split("#")[-1]
    body = {"ticket": ticket, "email": name + "@example.org"}
    assert c.post("/wechat/account", json=dict(**body, action="code")).is_success
    reg = dict(
        **body,
        action="register",
        name=name,
        code=inbox[body["email"]],
        password="demo-only-098",
    )
    r = c.post("/wechat/account", json=reg)
    assert r.is_success, r.text
    assert (
        "token" not in r.json() and not c.post("/wechat/account", json=reg).is_success
    )
    cmd = "绑定 " + r.json()["pin"]
    assert "已绑定云账号" not in text(w.bot, cmd, "outsider")
    assert "已绑定云账号" in text(w.bot, cmd, name)
    return w.s.get("bound:" + digest("wk01:" + name))


def test_end_to_end(env):
    _, _, w, _ = env
    auth = bind(env)
    bind(env, "bravo")

    def ask(t):
        return text(w.bot, t)

    assert "24小时" in ask("咖啡15元")
    assert "15.00" in ask("同意识别")
    assert w.bot.api.sync(auth)["entries"] == []
    assert "已完成" in ask("确认")
    assert "没有待确认" in ask("确认")
    assert "15.00" not in text(w.bot, "本月支出", "bravo")
    assert "15.00" in ask("消费分析")
    assert "16.00" in ask("把第1笔金额改为16")
    assert "已完成" in ask("确认")
    assert "历史" in ask("新建分类 饮品")
    assert "已完成" in ask("确认")
    assert "历史" in ask("添加规则 饮品 早餐,咖啡")
    assert "已完成" in ask("确认")
    assert "饮品" in ask("本月支出")
    assert "删除" in ask("删除1")
    assert "已取消" in ask("取消")
    assert "删除" in ask("删除1")
    assert "已完成" in ask("确认")
    assert "0 笔" in ask("本月支出")
    assert "绑定" in ask("解除绑定")
    assert "已解除" in ask("确认")
    assert "/wechat/bind#" in ask("本月支出")


def test_media_paging_and_conflicts(env):
    _, _, w, _ = env
    auth = bind(env)

    def ask(t):
        return text(w.bot, t)

    ask("咖啡15元")
    ask("同意识别")
    ask("确认")
    result = w.bot.handle(
        {
            "open_kfid": "wk01",
            "external_userid": "alpha",
            "msgtype": "image",
            "image": {"media_id": "file"},
        }
    )
    assert "跳过 1" in result, result
    ask("确认")
    entries = w.bot.api.sync(auth)["entries"]
    assert len(entries) == 2 and {bool(x["imageRound"]) for x in entries} == {
        True,
        False,
    }
    assert "6 笔" in ask("多笔6元")
    assert "未核对" in ask("确认")
    assert "5 笔" in ask("排除 2")
    assert "保存全部" in ask("下一页")
    assert "已完成" in ask("确认")
    assert "7 笔" in ask("全部明细")
    assert "删除" in ask("删除1")
    w.bot.api.sync(
        auth,
        entries=[
            {
                "id": str(uuid4()),
                "stamp": 1,
                "op": str(uuid4()),
                "time": None,
                "cents": 5,
                "kind": "支出",
                "note": "新",
            }
        ],
    )
    assert "其他设备" in ask("确认")
    assert "已清除" in (ask("清除识别资料") + ask("确认"))
    assert "已撤销" in ask("撤销授权")
    assert "24小时" in ask("咖啡15元")


def test_callback(env):
    cfg, c, w, _ = env

    def envelope(value):
        key = base64.b64decode(cfg["AES_KEY"] + "=")
        raw = (
            os.urandom(16)
            + len(value).to_bytes(4, "big")
            + value
            + cfg["CORP_ID"].encode()
        )
        pad = PKCS7(256).padder()
        enc = Cipher(algorithms.AES(key), modes.CBC(key[:16])).encryptor()
        cipher = base64.b64encode(
            enc.update(pad.update(raw) + pad.finalize()) + enc.finalize()
        ).decode()
        stamp = str(int(time.time()))
        signature = hashlib.sha1(
            "".join(sorted([cfg["TOKEN"], stamp, "abc", cipher])).encode()
        ).hexdigest()
        return {"timestamp": stamp, "nonce": "abc", "msg_signature": signature}, cipher

    path = "/wechat/callback"
    q, echo = envelope(b"echo")
    assert c.get(path, params=dict(**q, echostr=echo)).text == "echo"
    q["nonce"] = "bad"
    assert c.get(path, params=dict(**q, echostr=echo)).status_code == 403
    q, cipher = envelope(
        b"<xml><Event>kf_msg_or_event</Event><OpenKfId>wk01</OpenKfId><ToUserName>wwsample</ToUserName><Token>x</Token></xml>"
    )
    for _ in range(2):
        assert (
            c.post(
                path, params=q, content=f"<xml><Encrypt>{cipher}</Encrypt></xml>"
            ).text
            == "success"
        )
    item = {
        "origin": 3,
        "send_time": int(time.time()),
        "open_kfid": "wk01",
        "msgid": "msg01",
        "external_userid": "beta",
        "msgtype": "text",
        "text": {"content": "登录"},
    }
    w.wx.pull.side_effect = [
        {"has_more": 1, "msg_list": [], "next_cursor": "1"},
        {
            "has_more": 0,
            "msg_list": [item, item, {**item, "origin": 5, "msgid": "other"}],
            "next_cursor": "2",
        },
    ]
    w.pull()
    assert w.process() and not w.process()
    assert w.wx.send.call_count == 1
    event = {
        "msgtype": "event",
        "msgid": "welcome",
        "origin": 4,
        "send_time": int(time.time()),
        "event": {
            "event_type": "enter_session",
            "open_kfid": "wk01",
            "welcome_code": "hi",
        },
    }
    w.s.put("event", {"token": "t", "received": time.time()})
    w.wx.pull.side_effect = [{"has_more": 0, "msg_list": [event], "next_cursor": "2"}]
    w.pull()
    assert w.process() and w.wx.welcome.call_count == 1
    assert not w.s.get("event")
    assert w.s.get("cursor:wk01") == "2"


def test_expiration_password_and_voice(env, monkeypatch):
    _, c, w, inbox = env
    auth = bind(env)
    peer = digest("wk01:alpha")

    def ask(t):
        return text(w.bot, t)

    assert "验证码" in ask("123456")
    assert "分类" in ask("怎么修改分类")
    w.bot.transcribe = lambda raw: "语音早餐15元"
    prompt = w.bot.handle(
        {
            "open_kfid": "wk01",
            "external_userid": "alpha",
            "msgtype": "voice",
            "voice": {"media_id": "voice"},
        }
    )
    assert "同意识别" in prompt
    assert "15.00" in ask("同意识别")
    assert "已完成" in ask("确认")
    assert w.bot.api.sync(auth)["entries"][0]["textRound"]
    ticket = ask("找回密码").split("#")[-1]
    w.s.put("mail:" + peer, None)
    body = {"ticket": ticket, "email": "alpha@example.org", "reset": True}
    # The normal mail throttle must also apply to the WeChat password reset.
    assert (
        c.post("/wechat/account", json=dict(**body, action="code")).status_code == 400
    )
    w.s.put("mail:" + peer, None)
    monkeypatch.setattr(main, "time", lambda: time.time() + 61)
    assert c.post("/wechat/account", json=dict(**body, action="code")).is_success
    assert c.post(
        "/wechat/account",
        json=dict(
            **body,
            action="reset",
            code=inbox[body["email"]],
            password="another-demo-123",
        ),
    ).is_success
    assert "失效" in ask("本月支出")
    assert w.s.get("bound:" + peer) is None
    ticket = ask("绑定").split("#")[-1]
    w.s.put("ticket:" + digest(ticket), peer, -1)
    assert not c.post(
        "/wechat/account", json=dict(**body, action="code") | {"ticket": ticket}
    ).is_success
