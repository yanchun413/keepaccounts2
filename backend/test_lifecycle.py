import sqlite3

from fastapi.testclient import TestClient

from .main import create_app
from .test_sync import row


def test_downgrade_race(tmp_path):
    box = {}
    path = tmp_path / "test.db"
    with TestClient(create_app(path, lambda addr, pin: box.update(code=pin))) as c:
        email = {"email": "user@example.org"}
        login = {"name": "Abcd", "password": "test-user-secret"}

        def send(purpose):
            with sqlite3.connect(path) as db:
                db.execute("DELETE FROM limits")
            assert c.post("/api/code", json={**email, "purpose": purpose}).is_success
            return {**email, **box}

        def auth(result):
            return {"Authorization": "Bearer " + result.json()["token"]}

        a = auth(c.post("/api/verify", json={**send("login"), **login}))
        b = auth(c.post("/api/login", json=login))
        url = "/api/downgrade"
        assert (
            c.post(url, json={**send("login"), "cursor": 0}, headers=a).status_code
            == 400
        )
        proof = send("downgrade")
        assert c.post("/api/verify", json=proof).status_code == 400
        result = c.post("/api/sync", json={"entries": [row()]}, headers=b).json()
        assert c.post(url, json={**proof, "cursor": 0}, headers=a).status_code == 409
        assert c.post(
            url, json={**proof, "cursor": result["cursor"]}, headers=a
        ).is_success
        for h in (a, b):
            assert c.post("/api/sync", headers=h, json={}).status_code == 410
        assert c.post("/api/login", json=login).status_code == 401
        with sqlite3.connect(path) as db:
            for table in ("users", "sessions", "records", "codes"):
                assert db.execute("SELECT count(*) FROM " + table).fetchone()[0] == 0


def test_reset_invalidates_sessions(tmp_path):
    box = {}
    path = tmp_path / "password.db"
    with TestClient(create_app(path, lambda addr, pin: box.update(code=pin))) as c:
        email = {"email": "abc@example.org"}
        login = {"name": "Name", "password": "test-user-pass"}
        c.post("/api/code", json=email)
        session = c.post("/api/verify", json={**email, **login, **box}).json()
        with sqlite3.connect(path) as db:
            db.execute("DELETE FROM limits")
        c.post("/api/code", json={**email, "purpose": "password"})
        assert c.post(
            "/api/password", json={**email, **box, "password": "new-password"}
        ).is_success
        assert (
            c.post(
                "/api/me", headers={"Authorization": "Bearer " + session["token"]}
            ).status_code
            == 401
        )
        assert c.post("/api/login", json=login).status_code == 401
        assert c.post(
            "/api/login", json={**login, "password": "new-password"}
        ).is_success


def test_clear_guards_against_stale_writes(tmp_path):
    box = {}
    with TestClient(
        create_app(tmp_path / "reset.db", lambda addr, pin: box.update(code=pin))
    ) as c:
        email = {"email": "abc@example.org"}
        c.post("/api/code", json=email)
        result = c.post(
            "/api/verify",
            json={**email, **box, "name": "Test", "password": "test-user-pass"},
        ).json()
        h = {"Authorization": "Bearer " + result["token"]}
        batch = {"entries": [row()]}
        cursor = c.post("/api/sync", json=batch, headers=h).json()["cursor"]
        assert (
            c.post("/api/clear-book", json={"cursor": 0}, headers=h).status_code == 409
        )
        assert c.post("/api/clear-book", json={"cursor": cursor}, headers=h).is_success
        reset = c.post("/api/sync", headers=h, json={**batch, "cursor": cursor}).json()
        assert reset["reset"] and reset["entries"] == []
        assert (
            len(
                c.post(
                    "/api/sync",
                    headers=h,
                    json={"cursor": reset["cursor"], "entries": [row()]},
                ).json()["entries"]
            )
            == 1
        )


def test_change_email_requires_both_codes(tmp_path):
    box = {}
    path = tmp_path / "email.db"
    with TestClient(create_app(path, lambda addr, pin: box.update(code=pin))) as c:

        def proof(email, purpose):
            assert c.post(
                "/api/code", json={"email": email, "purpose": purpose}
            ).is_success
            return dict(email=email, **box)

        old = "abc@example.org"
        new = "xyz@example.org"
        user = c.post(
            "/api/verify",
            json={**proof(old, "login"), "name": "Test", "password": "local-test-pass"},
        ).json()
        h = {"Authorization": "Bearer " + user["token"]}
        with sqlite3.connect(path) as db:
            db.execute("DELETE FROM limits")
        data = {
            "current": proof(old, "current"),
            "replacement": proof(new, "replacement"),
        }
        bad = dict(
            data["replacement"],
            code=str((int(data["replacement"]["code"]) + 1) % 1000000).zfill(6),
        )
        assert (
            c.post(
                "/api/email", headers=h, json=dict(data, replacement=bad)
            ).status_code
            == 400
        )
        assert db.execute("SELECT email FROM users").fetchone()[0] == old
        assert c.post("/api/email", headers=h, json=data).is_success
        assert db.execute("SELECT email FROM users").fetchone()[0] == new
        db.close()
