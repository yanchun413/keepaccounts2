import sqlite3

from fastapi.testclient import TestClient

from .main import create_app


def test_admin_login(tmp_path):
    inbox = {}
    path = tmp_path / "preview.sqlite"
    with TestClient(
        create_app(path, lambda address, code: inbox.update(code=code)),
        base_url="https://testserver",
    ) as c:
        assert c.get("/manage", follow_redirects=False).status_code == 303
        assert c.get("/user").status_code == 200
        email = "user@example.org"
        c.post("/api/code", json={"email": email})
        data = {"name": "Tester", "password": "local-test-only"}
        assert c.post(
            "/api/verify", json={**data, "email": email, "code": inbox["code"]}
        ).is_success
        with sqlite3.connect(path) as db:
            db.execute("UPDATE users SET admin=1")
        session = c.post("/api/web-login", json=data).json()
        assert session["admin"]
        assert "管理台" in c.get("/manage").text
        assert c.post(
            "/api/admin", headers={"Authorization": "Bearer " + session["token"]}
        ).is_success
        with sqlite3.connect(path) as db:
            db.execute("UPDATE users SET admin=0")
        assert c.get("/manage").status_code == 403


def test_bootstrap_and_block(tmp_path, monkeypatch):
    monkeypatch.setenv("XL_ADMIN_EMAIL", "owner@example.org")
    inbox = {}
    with TestClient(
        create_app(tmp_path / "admin.db", lambda addr, pin: inbox.update(code=pin)),
        base_url="https://testserver",
    ) as c:

        def register(email, name):
            assert c.post("/api/code", json={"email": email}).is_success
            return c.post(
                "/api/web-verify",
                json=dict(
                    email=email, name=name, password="test-only-password", **inbox
                ),
            )

        assert register("stranger@example.org", "admin").status_code == 403
        user = register("abc@example.org", "abcd").json()
        actor = register("owner@example.org", "admin").json()
        assert actor["admin"]
        assert c.post("/manage/overview").json()["accounts"] == 2
        assert (
            c.post(
                "/manage/state", json={"id": actor["id"], "active": False}
            ).status_code
            == 403
        )
        assert c.post(
            "/manage/state", json={"id": user["id"], "active": False}
        ).is_success
        assert (
            c.post(
                "/api/me", headers={"Authorization": "Bearer " + user["token"]}
            ).status_code
            == 401
        )
