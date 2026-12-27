"""Small blue ledger API. No database or credentials from the legacy service."""

import hashlib
import os
import secrets
import smtplib
import sqlite3
import ssl
from contextlib import contextmanager
from email.message import EmailMessage
from pathlib import Path
from time import time
from typing import Literal
from uuid import uuid4

from fastapi import Cookie, FastAPI, Header, HTTPException, Response
from fastapi.exceptions import RequestValidationError
from fastapi.responses import FileResponse, JSONResponse, RedirectResponse
from fastapi.staticfiles import StaticFiles
from pydantic import Field

from .ledger import DEFAULTS, SCHEMA, Changes, Preferences, Strict, read_prefs, single_words, sync
from .operations import SCHEMA_KEYS, install

ROOT = Path(__file__).resolve().parent.parent
WEB = ROOT / "web"
SCHEMA_AUTH = """
CREATE TABLE IF NOT EXISTS users(
 id TEXT PRIMARY KEY, name TEXT UNIQUE COLLATE NOCASE, email TEXT UNIQUE COLLATE NOCASE,
 salt BLOB, password BLOB, admin INTEGER NOT NULL DEFAULT 0, active INTEGER NOT NULL DEFAULT 1
);
CREATE TABLE IF NOT EXISTS sessions(
 token TEXT PRIMARY KEY, user_id TEXT REFERENCES users(id), expires INTEGER
);
CREATE TABLE IF NOT EXISTS codes(
 email TEXT PRIMARY KEY, digest TEXT, sent INTEGER, attempts INTEGER DEFAULT 0
);
CREATE TABLE IF NOT EXISTS resets(user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE, rev INTEGER);
CREATE TABLE IF NOT EXISTS retired(token TEXT PRIMARY KEY);
CREATE TABLE IF NOT EXISTS limits(k TEXT PRIMARY KEY, n INTEGER, until INTEGER);
"""


class Login(Strict):
    name: str = Field(min_length=1, max_length=100)
    password: str = Field(min_length=1, max_length=128)


class Email(Strict):
    email: str = Field(pattern=r"^[^\s@]+@[^\s@]+\.[^\s@]+$", max_length=254)


class SendCode(Email):
    purpose: Literal["login", "downgrade", "password", "current", "replacement"] = (
        "login"
    )


class Proof(Email):
    code: str = Field(pattern=r"^[0-9]{6}$")


class Rebind(Strict):
    current: Proof
    replacement: Proof


class Clear(Strict):
    cursor: int = Field(ge=0)


class Downgrade(Proof):
    cursor: int = Field(ge=0)


class Reset(Proof):
    password: str = Field(min_length=8, max_length=128)


class AccountState(Strict):
    id: str
    active: bool


def check_code(db, body, purpose, consume=True):
    email = body.email.lower()
    row = db.execute("SELECT * FROM codes WHERE email=?", (email,)).fetchone()
    if not row or row["sent"] < time() - 300 or row["attempts"] >= 5:
        raise HTTPException(400, "验证码已失效")
    if not secrets.compare_digest(row["digest"], digest(purpose + ":" + body.code)):
        db.execute("UPDATE codes SET attempts=attempts+1 WHERE email=?", (email,))
        return JSONResponse({"detail": "验证码错误"}, status_code=400)
    if consume:
        db.execute("DELETE FROM codes WHERE email=?", (email,))


class Verify(Email):
    code: str = Field(pattern=r"^[0-9]{6}$")
    name: str | None = Field(default=None, pattern=r"^[A-Za-z][A-Za-z0-9]{3,19}$")
    password: str | None = Field(default=None, min_length=8, max_length=128)


def smtp(email, code):
    if not os.getenv("XL_SMTP_HOST"):
        raise HTTPException(503, "邮箱服务尚未配置")
    message = EmailMessage()
    message["Subject"] = "小蓝记账验证码"
    message["From"] = os.environ["XL_SMTP_USER"]
    message["To"] = email
    message.set_content(f"本次操作验证码 {code}，5 分钟内有效。请勿向他人透露。")
    with smtplib.SMTP_SSL(
        os.environ["XL_SMTP_HOST"], timeout=10, context=ssl.create_default_context()
    ) as client:
        client.login(os.environ["XL_SMTP_USER"], os.environ["XL_SMTP_PASSWORD"])
        client.send_message(message)


def digest(value):
    return hashlib.sha256(value.encode()).hexdigest()


def password_hash(value, salt):
    return hashlib.scrypt(value.encode(), salt=salt, n=2**15, r=8, p=3, maxmem=67108864)


def issue(db, user):
    if not user or not user["active"]:
        raise HTTPException(401, "账号不可用")
    token = secrets.token_urlsafe(32)

    db.execute(
        "INSERT INTO sessions VALUES(?,?,?)",
        (digest(token), user["id"], time() + 14 * 86400),
    )
    return {
        "token": token,
        "id": user["id"],
        "name": user["name"],
        "admin": bool(user["admin"]),
    }


def identify(db, auth):
    row = db.execute(
        """SELECT u.* FROM sessions s JOIN users u ON u.id=s.user_id
                        WHERE s.token=? AND s.expires>? AND u.active=1""",
        (digest(auth.removeprefix("Bearer ")), time()),
    ).fetchone()
    if not auth.startswith("Bearer ") or not row:
        if (
            auth.startswith("Bearer ")
            and db.execute(
                "SELECT 1 FROM retired WHERE token=?", (digest(auth[7:]),)
            ).fetchone()
        ):
            raise HTTPException(410, "原云账号已降级")
        raise HTTPException(401, "请重新登录云账号")
    return row


def create_app(path=None, send=smtp):
    path = Path(path or os.getenv("XL_DB", ROOT / "runtime" / "ledger.sqlite"))
    path.parent.mkdir(parents=True, exist_ok=True)

    @contextmanager
    def connection():
        db = sqlite3.connect(path, timeout=10)
        db.row_factory = sqlite3.Row
        db.execute("PRAGMA foreign_keys=ON")
        db.execute("PRAGMA secure_delete=ON")
        try:
            with db:
                db.execute("BEGIN IMMEDIATE")
                yield db
        finally:
            db.close()

    with connection() as db:
        db.executescript(SCHEMA_AUTH + SCHEMA + SCHEMA_KEYS)

    app = FastAPI(title="小蓝记账", docs_url=None, redoc_url=None, openapi_url=None)

    install(app, connection, identify)

    @app.middleware("http")
    async def headers(req, call_next):
        res = await call_next(req)
        res.headers["Cache-Control"] = "no-store"
        res.headers["X-Content-Type-Options"] = "nosniff"
        res.headers["Content-Security-Policy"] = (
            "default-src 'self'; frame-ancestors 'none'"
        )
        return res

    @app.exception_handler(RequestValidationError)
    async def invalid(req, exc):
        return JSONResponse({"detail": "请检查输入格式"}, status_code=422)

    def limit(key, count, seconds):
        with connection() as db:
            db.execute("DELETE FROM limits WHERE until<=?", (time(),))
            db.execute(
                """INSERT INTO limits VALUES(?,1,?)
                          ON CONFLICT(k) DO UPDATE SET n=n+1""",
                (key, time() + seconds),
            )
            if (
                db.execute("SELECT n FROM limits WHERE k=?", (key,)).fetchone()[0]
                > count
            ):
                raise HTTPException(429, "操作频繁，请稍后再试")

    @app.post("/api/code")
    def code(body: SendCode):
        email = body.email.lower()
        limit("mail:" + email, 1, 60)
        limit("outgoing", 60, 3600)
        pin = f"{secrets.randbelow(1000000):06d}"
        label = {
            "login": "登录或注册",
            "password": "设置新密码",
            "current": "更换绑定邮箱，验证原邮箱",
            "replacement": "更换绑定邮箱，验证新邮箱",
            "downgrade": "永久删除云账号与全部云账单",
        }[body.purpose]
        if send is smtp:
            send(email, f"【{label}】{pin}")
        else:
            send(email, pin)
        with connection() as db:
            db.execute("DELETE FROM codes WHERE sent<?", (time() - 300,))
            db.execute(
                "INSERT OR REPLACE INTO codes VALUES(?,?,?,0)",
                (email, digest(body.purpose + ":" + pin), time()),
            )
        return {"sent": True}

    @app.post("/api/verify")
    def verify(body: Verify):
        email = body.email.lower()
        with connection() as db:
            if error := check_code(db, body, "login"):
                return error
            if bool(body.name) != bool(body.password):
                raise HTTPException(400, "请填写完整的注册信息")
            if body.name and body.password:
                first = body.name.lower() == "admin"
                if first and email != os.getenv("XL_ADMIN_EMAIL", "").strip().lower():
                    raise HTTPException(403, "保留用户名")
                salt = secrets.token_bytes(16)
                try:
                    db.execute(
                        "INSERT INTO users(id,name,email,salt,password,admin) VALUES(?,?,?,?,?,?)",
                        (
                            str(uuid4()),
                            body.name,
                            email,
                            salt,
                            password_hash(body.password, salt),
                            int(first),
                        ),
                    )
                except sqlite3.IntegrityError:
                    raise HTTPException(409, "用户名或邮箱已注册")
            user = db.execute("SELECT * FROM users WHERE email=?", (email,)).fetchone()
            return issue(db, user)

    @app.post("/api/email")
    def rebind(body: Rebind, authorization: str = Header("")):
        with connection() as db:
            user = identify(db, authorization)
            email = body.replacement.email.lower()
            if body.current.email.lower() != user["email"].lower():
                raise HTTPException(403, "原邮箱不匹配")
            if db.execute("SELECT 1 FROM users WHERE email=?", (email,)).fetchone():
                raise HTTPException(409, "新邮箱已被绑定")
            for purpose in ("current", "replacement"):
                if error := check_code(
                    db, getattr(body, purpose), purpose, consume=False
                ):
                    return error
            db.execute("DELETE FROM codes WHERE email IN (?,?)", (user["email"], email))
            db.execute("UPDATE users SET email=? WHERE id=?", (email, user["id"]))
            return {"ok": True}

    @app.post("/api/password")
    def password(body: Reset):
        with connection() as db:
            if error := check_code(db, body, "password"):
                return error
            salt = secrets.token_bytes(16)
            email = body.email.lower()
            db.execute(
                "UPDATE users SET salt=?, password=? WHERE email=?",
                (salt, password_hash(body.password, salt), email),
            )
            db.execute(
                "DELETE FROM sessions WHERE user_id IN (SELECT id FROM users WHERE email=?)",
                (email,),
            )
            return {"ok": True}

    @app.post("/api/downgrade")
    def downgrade(body: Downgrade, authorization: str = Header("")):
        with connection() as db:
            user = identify(db, authorization)
            uid = (user["id"],)
            if user["email"].lower() != body.email.lower():
                raise HTTPException(403, "请使用绑定邮箱")
            latest = db.execute(
                "SELECT coalesce(max(rev),0) FROM records WHERE user_id=?", uid
            ).fetchone()[0]
            if body.cursor != latest:
                raise HTTPException(409, "其他设备刚修改了账本，请重新同步后再试")
            if error := check_code(db, body, "downgrade"):
                return error
            db.execute(
                "INSERT INTO retired SELECT token FROM sessions WHERE user_id=?", uid
            )
            for table in ("sessions", "records", "users"):
                column = "id" if table == "users" else "user_id"
                db.execute(f"DELETE FROM {table} WHERE {column}=?", uid)
            return {"ok": True}

    @app.post("/api/login")
    def login(body: Login):
        limit("all-password-logins", 90, 60)
        limit("login:" + body.name.lower(), 10, 300)
        with connection() as db:
            user = db.execute(
                "SELECT * FROM users WHERE name=?", (body.name,)
            ).fetchone()
        check = password_hash(body.password, user["salt"] if user else bytes(16))
        if not user or not secrets.compare_digest(check, user["password"]):
            raise HTTPException(401, "账号或密码错误")
        with connection() as db:
            return issue(
                db,
                db.execute(
                    "SELECT * FROM users WHERE id=? AND password=?",
                    (user["id"], user["password"]),
                ).fetchone(),
            )

    def pwa_session(result, response):
        if isinstance(result, JSONResponse):
            return result
        response.set_cookie("xl_pwa", result.pop("token"), path="/api/pwa",
                            secure=True, httponly=True, samesite="strict", max_age=14*86400)
        response.headers["Cache-Control"] = "no-store"
        return result

    @app.post("/api/pwa/login")
    def pwa_login(body: Login, response: Response):
        return pwa_session(login(body), response)

    @app.post("/api/pwa/verify")
    def pwa_verify(body: Verify, response: Response):
        return pwa_session(verify(body), response)

    def check_book(token, owner):
        auth = "Bearer " + token
        with connection() as db:
            if identify(db, auth)["id"] != owner:
                raise HTTPException(403, "已切换账号，请重新登录")
        return auth

    @app.post("/api/pwa/sync")
    def pwa_exchange(body: Changes, xl_pwa: str = Cookie(""), x_book: str = Header("")):
        return exchange(body, check_book(xl_pwa, x_book))

    @app.post("/api/pwa/logout")
    def pwa_logout(response: Response, xl_pwa: str = Cookie(""), x_book: str = Header("")):
        check_book(xl_pwa, x_book)
        response.delete_cookie("xl_pwa", path="/api/pwa")
        with connection() as db:
            db.execute("DELETE FROM sessions WHERE token=?", (digest(xl_pwa),))
        return {"ok": True}

    @app.post("/api/web-verify")
    def web_verify(body: Verify, response: Response):
        result = verify(body)
        return result if isinstance(result, JSONResponse) else cookie(result, response)

    @app.post("/api/web-login")
    def web_login(body: Login, response: Response):
        return cookie(login(body), response)

    def cookie(result, response):
        if not result["admin"]:
            response.delete_cookie("xl_admin", path="/manage")
        if result["admin"]:
            response.set_cookie(
                "xl_admin",
                result["token"],
                httponly=True,
                secure=True,
                samesite="strict",
                path="/manage",
            )
        return result

    @app.post("/api/logout")
    def logout(response: Response, authorization: str = Header("")):
        response.delete_cookie("xl_admin", path="/manage")
        with connection() as db:
            db.execute(
                "DELETE FROM sessions WHERE token=?",
                (digest(authorization.removeprefix("Bearer ")),),
            )
        return {"ok": True}

    @app.post("/api/clear-book")
    def clear_book(body: Clear, authorization: str = Header("")):
        with connection() as db:
            user = identify(db, authorization)
            uid = user["id"]
            rev = db.execute(
                "SELECT coalesce(max(rev),0) FROM records WHERE user_id=?", (uid,)
            ).fetchone()[0]
            if rev != body.cursor:
                raise HTTPException(409, "云账本已有改动，请先完成同步后重试")
            db.execute("DELETE FROM ledger_keys WHERE owner=?", (uid,))
            db.execute("DELETE FROM records WHERE user_id=?", (uid,))
            prefs = Preferences(
                stamp=int(time() * 1000), op=uuid4(), categories=DEFAULTS, rules=[]
            )
            result = sync(db, uid, Changes(prefs=prefs))
            db.execute(
                "INSERT OR REPLACE INTO resets VALUES(?,?)", (uid, result["cursor"])
            )
            return {"cursor": result["cursor"]}

    @app.post("/api/sync")
    def exchange(body: Changes, authorization: str = Header("")):
        with connection() as db:
            user = identify(db, authorization)
            # Check the revision under the same write lock as the confirmed operation.
            if body.requireCurrent:
                latest = db.execute(
                    "SELECT coalesce(max(rev),0) FROM records WHERE user_id=?", (user["id"],)
                ).fetchone()[0]
                if latest != body.cursor:
                    raise HTTPException(409, "账本已在其他设备更新，请重新查询后操作。")
            marker = db.execute(
                "SELECT rev FROM resets WHERE user_id=?", (user["id"],)
            ).fetchone()
            if marker and body.cursor < marker[0]:
                # A stale offline write must never repopulate a cleared account.
                output = sync(db, user["id"], Changes())
                output["reset"] = True
            else:
                if body.prefs and "icons" not in body.prefs.model_fields_set:
                    body.prefs.icons = {
                        k: v for k, v in read_prefs(db, user["id"]).get("icons", {}).items()
                        if k in body.prefs.categories
                    }
                if body.prefs:
                    prior = read_prefs(db, user["id"])
                    for field in ("nickname", "theme","avatar"):
                        if field not in body.prefs.model_fields_set and prior.get(field):
                            setattr(body.prefs, field, prior[field])
                if body.prefs and (not body.profileVersion or db.execute(
                    "SELECT 1 FROM records WHERE user_id=? AND key='prefs' AND rev>?",
                    (user["id"], body.cursor)
                ).fetchone()):
                    # Legacy clients echo the expanded rules when changing categories.
                    current = read_prefs(db, user["id"])["rules"]
                    if body.prefs.model_dump()["rules"] == single_words(current):
                        body.prefs = Preferences.model_validate(
                            {**body.prefs.model_dump(), "rules": current}
                        )
                output = sync(db, user["id"], body)
            if not body.grouped:
                output["prefs"]["rules"] = single_words(output["prefs"]["rules"])
            return dict(
                **output, id=user["id"], name=user["name"], admin=bool(user["admin"])
            )

    @app.post("/api/me")
    def me(authorization: str = Header("")):
        with connection() as db:
            user = identify(db, authorization)
            return {
                "id": user["id"],
                "name": user["name"],
                "admin": bool(user["admin"]),
            }

    @app.get("/")
    def site():
        return FileResponse(WEB / "index.html")

    @app.get("/api/health")
    def health():
        return {"service": "keepaccounts2", "status": "ok"}

    @app.get("/assets/ledger.js")
    def shared_ledger():
        return FileResponse(ROOT / "miniprogram" / "ledger.js")

    @app.get("/user")
    def sign_in():
        return FileResponse(WEB / "user.html")

    @app.get("/manage")
    def console(xl_admin: str = Cookie(""), authorization: str = Header("")):
        with connection() as db:
            try:
                user = identify(db, authorization or "Bearer " + xl_admin)
            except HTTPException:
                return RedirectResponse("/user", status_code=303)
            if not user["admin"]:
                raise HTTPException(403, "需要管理员权限")
            return FileResponse(WEB / "admin.html")

    @app.post("/api/admin/state")
    def account_state(body: AccountState, authorization: str = Header("")):
        with connection() as db:
            actor = identify(db, authorization)
            if not actor["admin"] or actor["id"] == body.id:
                raise HTTPException(403, "无权修改此账号")
            if not db.execute(
                "UPDATE users SET active=? WHERE id=?", (body.active, body.id)
            ).rowcount:
                raise HTTPException(404, "账号不存在")
            if not body.active:
                db.execute("DELETE FROM sessions WHERE user_id=?", (body.id,))
            return {"ok": True}

    @app.post("/api/admin")
    @app.get("/api/admin")
    def admin(authorization: str = Header("")):
        with connection() as db:
            if not identify(db, authorization)["admin"]:
                raise HTTPException(403, "需要管理员权限")
            users = [
                dict(row)
                for row in db.execute(
                    "SELECT id,name,admin,active FROM users ORDER BY name"
                )
            ]
            return {
                "accounts": len(users),
                "users": users,
                "self": identify(db, authorization)["id"],
            }

    @app.post("/manage/overview")
    def console_data(xl_admin: str = Cookie("")):
        return admin("Bearer " + xl_admin)

    @app.post("/manage/state")
    def console_state(body: AccountState, xl_admin: str = Cookie("")):
        return account_state(body, "Bearer " + xl_admin)

    @app.post("/manage/logout")
    def console_exit(response: Response, xl_admin: str = Cookie("")):
        return logout(response, "Bearer " + xl_admin)

    app.mount("/assets", StaticFiles(directory=WEB / "assets", check_dir=False))
    return app
