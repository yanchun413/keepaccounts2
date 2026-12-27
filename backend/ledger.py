import base64
"""Shared cloud ledger. Each principal owns a separate namespace."""
import json
import sqlite3
from datetime import datetime
from typing import Annotated, Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

DEFAULTS = ["餐饮", "交通", "购物", "住房", "生活", "医疗", "娱乐", "工资", "其他"]
Label = Annotated[str, Field(min_length=1, max_length=40)]


class Strict(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)


class Version(Strict):
    stamp: int = Field(ge=0, le=9007199254740991)
    op: UUID


class Rule(Strict):
    word: str = Field(min_length=1, max_length=20000)

    @field_validator("word")
    @classmethod
    def normalize(cls, raw):
        words = [w.strip() for w in raw.replace("，", ",").split(",") if w.strip()]
        if len(words) > 300:
            raise ValueError(f"这条规则有 {len(words)} 个关键词，最多 300 个，请删减 {len(words)-300} 个或拆成两条规则")
        if not words or any(len(w) > 40 for w in words):
            raise ValueError("请填写关键词，每个关键词最多 40 个字")
        return ",".join(words)

    category: Label
    enabled: bool = True


class Preferences(Version):
    nickname: Label | None = None
    avatar: str | None = Field(default=None,max_length=160000)

    @field_validator("avatar")
    @classmethod
    def picture(cls, value):
        if value:
            raw=base64.b64decode(value,validate=True)
            if not raw.startswith(b"\x89PNG\r\n\x1a\n") or len(raw)<33 or not all(1<=int.from_bytes(raw[i:i+4],"big")<=256 for i in (16,20)):
                raise ValueError("头像必须是 256 像素以内的 PNG")
        return value
    theme: Literal["sky","mint","pink","purple","orange","dark","system"] | None = None
    icons: dict[Label, Label] = Field(default_factory=dict, max_length=500)
    checkAll: bool = True
    allowNewCategory: bool | None = None
    categories: list[Label] = Field(min_length=1, max_length=500)
    rules: list[Rule] = Field(max_length=1000)

    @model_validator(mode="after")
    def valid(self):
        if sum(r.word.count(",") + 1 for r in self.rules) > 1000:
            raise ValueError("所有规则合计最多 1000 个关键词")
        if any(k not in self.categories for k in self.icons):
            raise ValueError("图标必须属于本账号的分类")
        if len(set(self.categories)) != len(self.categories):
            raise ValueError("分类重复")
        if any(r.category not in self.categories for r in self.rules):
            raise ValueError("规则必须指向已有分类")
        return self


class Entry(Version):
    id: UUID
    cents: int = Field(ge=0, le=999999999999, strict=True)
    kind: Literal["支出", "收入", "不计收支"]
    time: str | None
    note: str = Field(max_length=500)
    manual: Label | None = None
    ai: Label | None = None
    imageRound: UUID | None = None
    textRound: UUID | None = None
    deleted: bool = False

    @model_validator(mode="after")
    def valid(self):
        if self.time is not None:
            parsed = datetime.strptime(self.time, "%Y-%m-%d %H:%M:%S")
            if parsed.strftime("%Y-%m-%d %H:%M:%S") != self.time:
                raise ValueError("交易时间须精确到秒")
        if self.imageRound and self.textRound:
            raise ValueError("轮次冲突")
        if self.ai and not (self.imageRound or self.textRound):
            raise ValueError("手动账单没有 AI 分类")
        return self


def single_words(rules):
    return [{**r, "word": w} for r in rules for w in r["word"].split(",")]


class Changes(Strict):
    requireCurrent: bool = False
    profileVersion: bool = False
    grouped: bool = False
    entries: list[Entry] = Field(default_factory=list, max_length=500)
    prefs: Preferences | None = None
    cursor: int = Field(default=0, ge=0)


SCHEMA = """
CREATE TABLE IF NOT EXISTS records (
    user_id TEXT NOT NULL REFERENCES users(id), key TEXT NOT NULL,
    stamp INTEGER NOT NULL, op TEXT NOT NULL, body TEXT NOT NULL,
    rev INTEGER PRIMARY KEY AUTOINCREMENT, UNIQUE(user_id,key)
);
CREATE INDEX IF NOT EXISTS revisions ON records(user_id,rev);
"""


def read_prefs(db, uid):
    row = db.execute("SELECT body FROM records WHERE user_id=? AND key='prefs'", (uid,)).fetchone()
    return json.loads(row[0]) if row else dict(
        stamp=0, op=str(UUID(int=0)), categories=DEFAULTS, rules=[], checkAll=True
    )


def sync(db: sqlite3.Connection, uid: str, changes: Changes):
    # A single transaction serializes conflicting edits. Include the current
    # winner for stale writes even if its revision predates the client's cursor.
    def merge(key, value):
        prev = db.execute("SELECT stamp,op FROM records WHERE user_id=? AND key=?",
                          (uid, key)).fetchone()
        version = (value.stamp, str(value.op))
        if not prev or version > tuple(prev):
            db.execute("INSERT OR REPLACE INTO records(user_id,key,stamp,op,body) VALUES(?,?,?,?,?)",
                       (uid, key, *version, value.model_dump_json(exclude_none=key == "prefs")))

    if changes.prefs:
        merge("prefs", changes.prefs)
    for row in changes.entries:
        merge(str(row.id), row)
    prefs = read_prefs(db, uid)
    # Clients recompute keyword results on receipt of updated preferences.
    # Derived values never change an entry's own edit timestamp.
    result = {}
    cursor = changes.cursor
    touched = {str(e.id) for e in changes.entries}
    for key, raw, rev in db.execute(
        "SELECT key,body,rev FROM records WHERE user_id=? AND rev>? ORDER BY rev",
        (uid, changes.cursor)
    ):
        cursor = rev
        if key != "prefs":
            result[key] = json.loads(raw)
    for key in touched - result.keys():
        result[key] = json.loads(db.execute(
            "SELECT body FROM records WHERE user_id=? AND key=?", (uid, key)
        ).fetchone()[0])
    return dict(entries=list(result.values()), prefs=prefs, cursor=cursor)

