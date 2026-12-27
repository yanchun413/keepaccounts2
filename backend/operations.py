"""Account-scoped ledger access. Never accept a caller-supplied owner."""

import hmac
import json
import os
import re
import secrets
from time import time
from typing import Annotated, Literal
from uuid import UUID, uuid4, uuid5

from fastapi import Body, Header, HTTPException
from pydantic import Field, ValidationError

from .ledger import Changes, Entry, Label, Preferences, Rule, Strict, read_prefs, sync

SCHEMA_KEYS = """
CREATE TABLE IF NOT EXISTS ledger_keys(
 owner TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
 selector TEXT UNIQUE NOT NULL, expires INTEGER NOT NULL);
CREATE TRIGGER IF NOT EXISTS revoke_ledger_key
 AFTER UPDATE OF password,email,active ON users
 BEGIN DELETE FROM ledger_keys WHERE owner=NEW.id; END;
"""
WEEK = 7 * 86400


def token(row):
    secret = os.getenv("XL_KEY_SECRET", "")
    if len(secret) < 32:
        raise HTTPException(503, "操作密钥服务尚未配置")
    message = f"ledger-v1:{row['owner']}:{row['selector']}:{row['expires']}"
    mac = hmac.digest(secret.encode(), message.encode(), "sha256").hex()
    return f"xl1_{row['selector']}_{mac}"


def authenticate(db, auth):
    invalid = HTTPException(401, "操作密钥无效或已过期")
    match = re.fullmatch(r"Bearer xl1_([0-9a-f]{32})_[0-9a-f]{64}", auth)
    if not match:
        raise invalid
    row = db.execute(
        """SELECT k.* FROM ledger_keys k JOIN users u ON u.id=k.owner
              WHERE k.selector=? AND k.expires>? AND u.active=1""",
        (match[1], int(time())),
    ).fetchone()
    if not row or not hmac.compare_digest(token(row), auth[7:]):
        raise invalid
    return row["owner"]


Kind = Literal["支出", "收入", "不计收支"]
Cents = Annotated[int, Field(strict=True, ge=0, le=999999999999)]
Note = Annotated[str, Field(max_length=500)]


class ListEntries(Strict):
    action: Literal["list"]
    after: int = Field(default=0, ge=0, le=2**63 - 1)
    limit: int = Field(default=100, ge=1, le=500)


class GetPrefs(Strict):
    action: Literal["settings"]


class SetPrefs(Strict):
    action: Literal["configure"]
    op: UUID
    categories: list[Label] | None = Field(default=None, min_length=1, max_length=500)
    icons: dict[Label, Label] | None = Field(default=None, max_length=500)
    rules: list[Rule] | None = Field(default=None, max_length=1000)
    checkAll: bool | None = None


class NewEntry(Strict):
    kind: Kind
    cents: Cents
    time: str | None = None
    note: Note = ""
    manual: Label | None = None


class Import(Strict):
    action: Literal["import"]
    requestId: UUID
    entries: list[NewEntry] = Field(min_length=1, max_length=500)


class Delete(Strict):
    action: Literal["delete"]
    id: UUID
    op: UUID


class Edit(Strict):
    action: Literal["update"]
    id: UUID
    op: UUID
    kind: Kind | None = None
    cents: Cents | None = None
    time: str | None = None
    note: Note | None = None
    manual: Label | None = None


def version(prev=None):
    return {
        "op": uuid4(),
        "stamp": max(int(time() * 1000), (prev or {}).get("stamp", 0) + 1),
    }


def classify(row, prefs):
    note = row["note"].lower()
    keyword = next(
        (
            rule["category"]
            for rule in prefs["rules"]
            if rule["enabled"] and any(w in note for w in rule["word"].lower().split(",") if w)
        ),
        None,
    )
    return {
        **row,
        "keyword": keyword,
        "category": row["manual"] or keyword or row["ai"] or "未分类",
    }


def operate(db, uid, body):
    prefs = read_prefs(db, uid)

    def check_manual(value):
        if value is not None and value not in prefs["categories"]:
            raise HTTPException(422, "请先创建指定分类")

    def current(row):
        if row["op"] != str(body.op):
            raise HTTPException(409, "数据已变化，请重新读取后修改")

    if isinstance(body, GetPrefs):
        return prefs
    if isinstance(body, ListEntries):
        rows = db.execute(
            """SELECT rev,body FROM records WHERE user_id=? AND key!='prefs'
              AND rev>? ORDER BY rev LIMIT ?""",
            (uid, body.after, body.limit + 1),
        ).fetchall()
        page = rows[: body.limit]
        return {
            "entries": [
                classify(x, prefs)
                for r in page
                if not (x := json.loads(r["body"]))["deleted"]
            ],
            "next": page[-1]["rev"] if len(rows) > body.limit else None,
        }
    cursor = db.execute(
        "SELECT coalesce(max(rev),0) FROM records WHERE user_id=?", (uid,)
    ).fetchone()[0]
    if isinstance(body, SetPrefs):
        current(prefs)
        changes = body.model_dump(exclude={"op", "action"}, exclude_none=True)
        if not changes:
            raise HTTPException(422, "没有配置变更")
        if "categories" in changes and "icons" not in changes:
            changes["icons"] = {k: v for k, v in prefs.get("icons", {}).items() if k in changes["categories"]}
        updated = Preferences.model_validate({**prefs, **changes, **version(prefs)})
        removed = set(prefs["categories"]) - set(updated.categories)
        if removed:
            for record in db.execute(
                "SELECT body FROM records WHERE user_id=? AND key!='prefs'", (uid,)
            ):
                item = json.loads(record[0])
                if not item["deleted"] and (
                    item["manual"] in removed or item["ai"] in removed
                ):
                    raise HTTPException(409, "分类仍有账单使用")
        return sync(db, uid, Changes(cursor=cursor, prefs=updated))["prefs"]

    if isinstance(body, Import):
        entries = []
        for index, item in enumerate(body.entries):
            check_manual(item.manual)
            key = uuid5(body.requestId, f"{uid}:{index}")
            if db.execute(
                "SELECT 1 FROM records WHERE user_id=? AND key=?", (uid, str(key))
            ).fetchone():
                raise HTTPException(409, "该批次已经导入")
            entries.append(Entry(**item.model_dump(), id=key, **version()))
    else:
        record = db.execute(
            "SELECT body FROM records WHERE user_id=? AND key=?", (uid, str(body.id))
        ).fetchone()
        if not record or (old := json.loads(record[0]))["deleted"]:
            raise HTTPException(404, "账单不存在")
        current(old)
        if isinstance(body, Delete):
            changes = {"deleted": True}
        else:
            changes = body.model_dump(
                exclude={"id", "op", "action"}, exclude_unset=True
            )
            if not changes:
                raise HTTPException(422, "没有账单变更")
            check_manual(body.manual)
        entries = [Entry.model_validate({**old, **changes, **version(old)})]
    result = sync(db, uid, Changes(entries=entries, cursor=cursor))
    return {"entries": [classify(row, prefs) for row in result["entries"]]}


def install(app, connection, identify):
    @app.post("/api/key/{action}")
    def manage(
        action: Literal["status", "show", "rotate", "revoke"],
        authorization: str = Header(""),
    ):
        with connection() as db:
            owner = identify(db, authorization)["id"]
            now = int(time())
            db.execute("DELETE FROM ledger_keys WHERE expires<=?", (now,))
            if action == "rotate":
                db.execute(
                    """INSERT INTO ledger_keys VALUES(?,?,?) ON CONFLICT(owner)
                  DO UPDATE SET selector=excluded.selector,expires=excluded.expires""",
                    (owner, secrets.token_hex(16), now + WEEK),
                )
            if action == "revoke":
                db.execute("DELETE FROM ledger_keys WHERE owner=?", (owner,))
            row = db.execute(
                "SELECT * FROM ledger_keys WHERE owner=?", (owner,)
            ).fetchone()
            if not row:
                return {"expires": None, "remaining": 0}
            result = {"expires": row["expires"], "remaining": row["expires"] - now}
            if action in ("show", "rotate"):
                result["key"] = token(row)
            return result

    @app.post("/api/v1/ledger")
    def ledger(
        body: Annotated[
            ListEntries | GetPrefs | SetPrefs | Import | Edit | Delete,
            Body(discriminator="action"),
        ],
        authorization: str = Header(""),
    ):
        with connection() as db:
            owner = authenticate(db, authorization)
            try:
                return operate(db, owner, body)
            except ValidationError:
                raise HTTPException(422, "请检查时间、金额、分类和规则") from None
