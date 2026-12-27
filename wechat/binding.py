import secrets
import time

from .session import digest

TTL = 14 * 86400


class Binding:
    def __init__(self, store, api):
        self.store, self.api = store, api

    def invite(self, peer):
        token = secrets.token_urlsafe(32)
        key = "ticket:" + digest(token)
        with self.store.lock:
            self.store.put("proof:" + peer, None)
            self.store.put("link:" + peer, key)
            self.store.put(key, peer)
        return (
            "仅支持云账号。请在微信内打开以下页面，注册、绑定或找回密码。链接 10 分钟有效，请勿转发，也不要在聊天里发送密码或邮箱验证码。\nhttps://keepaccounts2.example.com/wechat/bind#"
            + token
        )

    def submit(self, data):
        key = "ticket:" + digest(data.ticket)
        s = self.store
        with s.lock:
            peer = s.get(key)
            if (
                not peer
                or s.get("link:" + peer) != key
                or (
                    s.get("bound:" + peer)
                    and not (
                        data.action == "reset" or data.action == "code" and data.reset
                    )
                )
            ):
                raise ValueError("链接已失效，请回到微信发送「绑定」")
            if data.action == "code":
                if s.get("mail:" + peer):
                    raise ValueError("请稍后再发送验证码")
                s.put("mail:" + peer, True, 60)
                return self.api.call(
                    "code",
                    {
                        "email": data.email,
                        "purpose": "password" if data.reset else "login",
                    },
                )
            if data.action == "reset":
                result = self.api.call(
                    "password",
                    {"email": data.email, "code": data.code, "password": data.password},
                )
                s.put(key, None)
                return result
            values = {"email": data.email, "code": data.code}
            if data.action == "register":
                values.update(name=data.name, password=data.password)
            result = self.api.call("verify", values)
            s.put(key, None)
            pin = secrets.token_hex(4).upper()
            s.put(
                "proof:" + peer,
                {
                    "pin": digest(pin),
                    "auth": result,
                    "tries": 0,
                    "until": time.time() + 300,
                },
                300,
            )
            return {"pin": pin, "name": result["name"]}

    def confirm(self, peer, pin):
        s = self.store
        with s.lock:
            key = "proof:" + peer
            pending = s.get(key)
            if not pending or pending["until"] <= time.time():
                return "绑定码已失效，请重新发送「绑定」。"
            if not secrets.compare_digest(pending["pin"], digest(pin)):
                pending["tries"] += 1
                s.put(
                    key,
                    pending if pending["tries"] < 5 else None,
                    max(0, pending["until"] - time.time()),
                )
                return "绑定码错误，请检查页面上的 8 位绑定码。"
            s.put(key, None)
            auth = pending["auth"]
            owner = "owner:" + auth["id"]
            if s.get(owner) not in (None, peer) or s.get("bound:" + peer):
                self.api.call("logout", {}, auth)
                return "账号已绑定，请先在原微信发送「解除绑定」。"
            s.put(owner, peer, TTL)
            s.put("bound:" + peer, auth, TTL)
            s.put("link:" + peer, None)
            return (
                "已绑定云账号 "
                + auth["name"]
                + "。发送「帮助」查看用法，发送「本月支出」试试。"
            )

    def forget(self, peer, auth):
        s = self.store
        with s.lock:
            if s.get("owner:" + auth["id"]) == peer:
                s.put("owner:" + auth["id"], None)
            for prefix in (
                "bound",
                "proof",
                "link",
                "pending",
                "list",
                "page",
                "consent",
                "request",
            ):
                s.put(prefix + ":" + peer, None)
