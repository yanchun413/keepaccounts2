import base64
import decimal
import re
import time
from datetime import datetime, timedelta, timezone
from uuid import NAMESPACE_URL, uuid4, uuid5

import httpx

CN = timezone(timedelta(hours=8))
KINDS = ("支出", "收入", "不计收支")


class Expired(Exception):
    pass


class API:
    def __init__(self):
        self.cloud = httpx.Client(
            base_url="http://127.0.0.1:24877/api/", trust_env=False, timeout=20
        )
        self.ai = httpx.Client(
            base_url="http://127.0.0.1:24878/api/", trust_env=False, timeout=120
        )

    def call(self, path, data, auth=None):
        server = self.ai if path in ("bills", "clear") else self.cloud
        headers = {"Authorization": "Bearer " + auth["token"]} if auth else {}
        res = server.post(path, json=data, headers=headers)
        if auth and (
            res.status_code in (401, 410)
            or (res.status_code == 403 and server is self.cloud)
        ):
            raise Expired()
        if res.is_error:
            if res.status_code >= 500:
                raise ValueError("服务暂不可用，请稍后重试。")
            msg = res.json().get("detail")
            raise ValueError(msg if isinstance(msg, str) else "请检查输入格式。")
        return res.json()

    def sync(self, auth, **change):
        result = self.call(
            "sync", dict(grouped=True, profileVersion=True, **change), auth
        )
        if result["id"] != auth["id"]:
            raise Expired()
        if result.get("reset"):
            raise ValueError("云端已清空，请重新查询。")
        return result


def cents(value):
    if not re.fullmatch(r"[0-9]{1,10}(?:\.[0-9]{1,2})?", str(value)):
        raise ValueError("金额需为正数，最多两位小数。")
    n = int(decimal.Decimal(str(value)) * 100)
    if n < 1:
        raise ValueError("金额须大于 0 元。")
    return n


def version(old=None):
    return {
        "op": str(uuid4()),
        "stamp": max(int(time.time() * 1000), (old or {}).get("stamp", 0) + 1),
    }


def category(row, prefs):
    text = row["note"].lower()
    for rule in prefs["rules"]:
        if rule["enabled"] and any(
            w.strip().lower() in text for w in rule["word"].split(",") if w.strip()
        ):
            return row.get("manual") or rule["category"]
    return row.get("manual") or row.get("ai") or "未分类"


def line(row, prefs):
    return f"{row['kind']} {row['cents'] / 100:.2f} 元 · {category(row, prefs)} · {row['note'][:32]} · {row['time'] or '时间未定'}"


def recognize(api, auth, device, book, raw, image):
    prefs = book["prefs"]
    rid = str(uuid4())
    payload = {
        "deviceKey": device,
        "round": rid,
        "categories": prefs["categories"],
        "rules": prefs["rules"],
        "today": datetime.now(CN).date().isoformat(),
    }
    if image:
        if raw.startswith(b"\xff\xd8\xff"):
            mime = "jpeg"
        elif raw.startswith(b"\x89PNG\r\n\x1a\n"):
            mime = "png"
        else:
            raise ValueError("请发送 JPG 或 PNG 账单截图。")
        payload["images"] = [
            "data:image/" + mime + ";base64," + base64.b64encode(raw).decode()
        ]
    else:
        payload["text"] = raw
    parsed = api.call("bills", payload, auth)["rows"]
    seen = {
        (r["time"], r["cents"])
        for r in book["entries"]
        if not r["deleted"]
        and r["time"]
        and (prefs.get("checkAll", True) or r.get("imageRound") or r.get("textRound"))
    }
    result = []
    for i, r in enumerate(parsed):
        kind = r.get("kind")
        if kind not in KINDS:
            raise ValueError("未能确认收支类型，请补充说明后重试。")
        amount = cents(r.get("amount"))
        dt = r.get("time")
        if dt:
            if re.fullmatch(r"\d{4}-\d\d-\d\d \d\d:\d\d", str(dt)):
                dt += ":00"
            try:
                dt = datetime.strptime(dt, "%Y-%m-%d %H:%M:%S").strftime(
                    "%Y-%m-%d %H:%M:%S"
                )
            except (ValueError, TypeError):
                dt = None
        if dt and (dt, amount) in seen:
            continue
        seen.add((dt, amount))
        cat = r.get("category")
        result.append(
            dict(
                id=str(uuid5(NAMESPACE_URL, rid + str(i))),
                kind=kind,
                cents=amount,
                time=dt or None,
                note=str(r.get("note") or "")[:500],
                ai=cat if cat in prefs["categories"] else None,
                **{"imageRound" if image else "textRound": rid},
                **version(),
            )
        )
    if len(result) > 500:
        raise ValueError("识别超过 500 笔，请拆分截图后重新发送。")
    return result, len(parsed) - len(result)
