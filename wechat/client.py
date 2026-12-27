import json
import time

import httpx


class Client:
    def __init__(self, config):
        self.cfg = config
        self.http = httpx.Client(
            base_url="https://qyapi.weixin.qq.com/cgi-bin/", timeout=12, trust_env=False
        )
        self.until = 0

    def call(self, path, body=None, media=None):
        for _ in range(2):
            if time.monotonic() >= self.until:
                auth = (
                    self.http.get(
                        "gettoken",
                        params={
                            "corpid": self.cfg["CORP_ID"],
                            "corpsecret": self.cfg["SECRET"],
                        },
                    )
                    .raise_for_status()
                    .json()
                )
                self.token = auth["access_token"]
                self.until = time.monotonic() + int(auth["expires_in"]) - 180
            params = {"access_token": self.token}
            if media:
                params["media_id"] = media
                with self.http.stream("GET", path, params=params) as r:
                    r.raise_for_status()
                    raw = bytearray()
                    for block in r.iter_bytes():
                        raw.extend(block)
                        if len(raw) > 15_000_000:
                            raise ValueError("文件过大")
                    if not raw.startswith(b"{"):
                        return bytes(raw)
                    result = json.loads(raw)
            else:
                result = (
                    self.http.post(path, params=params, json=body)
                    .raise_for_status()
                    .json()
                )
            if result.get("errcode") in (40014, 42001):
                self.until = 0
                continue
            if result.get("errcode") or media:
                raise RuntimeError("WeCom error {}".format(result.get("errcode")))
            return result
        raise RuntimeError("WeCom login failed")

    def pull(self, token, cursor):
        payload = {"open_kfid": self.cfg["KF_ID"], "limit": 100, "voice_format": 1}
        if cursor:
            payload["cursor"] = cursor
        if token:
            payload["token"] = token
        return self.call("kf/sync_msg", payload)

    def send(self, peer, mid, text):
        return self.call(
            "kf/send_msg",
            {
                "touser": peer,
                "open_kfid": self.cfg["KF_ID"],
                "msgid": mid,
                "msgtype": "text",
                "text": {"content": text},
            },
        )

    def media(self, media_id):
        return self.call("media/get", media=media_id)

    def welcome(self, code, mid):
        return self.call(
            "kf/send_msg_on_event",
            {
                "code": code,
                "msgid": mid,
                "msgtype": "text",
                "text": {
                    "content": "你好，我是小蓝助手。发送「绑定」注册或连接云账号，已绑定可发「帮助」。请不要在聊天中发送邮箱验证码或密码。"
                },
            },
        )
