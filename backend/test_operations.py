import sqlite3
from uuid import uuid4

from fastapi.testclient import TestClient

from . import operations
from .main import create_app


def test_scoped_api(tmp_path, monkeypatch):
    monkeypatch.setenv("XL_KEY_SECRET", "t" * 64)
    now = [1800000000]
    monkeypatch.setattr(operations, "time", lambda: now[0])
    inbox = {}
    path = tmp_path / "keys.db"
    with TestClient(create_app(path, lambda a, p: inbox.update(code=p))) as c:

        def auth(key):
            return {"Authorization": "Bearer " + key}

        def register(name):
            email = name + "@example.org"
            assert c.post("/api/code", json={"email": email}).is_success
            r = c.post(
                "/api/verify",
                json={
                    "email": email,
                    "code": inbox["code"],
                    "name": name,
                    "password": "only-for-test",
                },
            )
            return auth(r.json()["token"])

        def key(user, action):
            return c.post("/api/key/" + action, json={}, headers=user)

        def api(h, action, **args):
            return c.post("/api/v1/ledger", headers=h, json={"action": action, **args})

        a, b = register("Alpha"), register("Beta")
        assert key(a, "status").json()["expires"] is None
        k = key(a, "rotate").json()
        assert k["expires"] == now[0] + 604800
        ka = auth(k["key"])
        kb = auth(key(b, "rotate").json()["key"])
        assert "key" not in key(a, "status").json()
        assert key(a, "show").json() == k
        assert api(a, "list").status_code == 401
        assert key(ka, "rotate").status_code == 401
        for uri in ["sync", "admin", "me", "clear-book"]:
            assert (
                c.post(
                    "/api/" + uri,
                    json={"cursor": 0} if uri == "clear-book" else {},
                    headers=ka,
                ).status_code
                == 401
            )
        assert api(ka, "list", user_id="Beta").status_code == 422
        item = {
            "kind": "支出",
            "note": "早餐",
            "time": "2026-12-20 07:20:03",
            "cents": 1550,
        }
        rid = str(uuid4())
        for bad in [
            {"imageRound": rid},
            {"textRound": rid},
            {"ai": "餐饮"},
            {"user_id": "Beta"},
            {"time": "bad"},
        ]:
            assert (
                api(
                    ka, "import", entries=[item, {**item, **bad}], requestId=rid
                ).status_code
                == 422
            )
        assert api(ka, "list").json()["entries"] == []
        x, y = api(ka, "import", entries=[item, item], requestId=rid).json()["entries"]
        assert (
            x["id"] != y["id"] and x["imageRound"] == x["textRound"] == x["ai"] == None
        )
        assert api(ka, "import", entries=[item], requestId=rid).status_code == 409
        assert api(kb, "list").json()["entries"] == []
        ref = {"id": x["id"], "op": x["op"]}
        for action in ["update", "delete"]:
            assert api(kb, action, **ref).status_code == 404
        assert len(api(ka, "list", limit=1).json()["entries"]) == 1
        prefs = api(ka, "settings").json()
        changes = {
            "categories": prefs["categories"] + ["早餐店"],
            "rules": [{"word": "豆浆, 早 , ,面包", "category": "早餐店"}],
        }
        assert api(ka, "configure", op=prefs["op"], **changes).is_success
        assert api(ka, "configure", op=prefs["op"], **changes).status_code == 409
        assert api(kb, "settings").json() == prefs
        assert api(ka, "list").json()["entries"][0]["category"] == "早餐店"
        result = api(ka, "update", **ref, manual="交通").json()["entries"][0]
        assert result["category"] == "交通"
        assert api(ka, "delete", **ref).status_code == 409
        assert api(ka, "delete", id=x["id"], op=result["op"]).is_success
        assert len(api(ka, "list").json()["entries"]) == 1
        session_data = c.post("/api/sync", json={}, headers=a).json()
        assert len(session_data["entries"]) == 2
        assert [r["word"] for r in session_data["prefs"]["rules"]] == ["豆浆", "早", "面包"]
        grouped = c.post("/api/sync", json={"grouped": True}, headers=a).json()
        assert [r["word"] for r in grouped["prefs"]["rules"]] == ["豆浆,早,面包"]
        k2 = auth(key(a, "rotate").json()["key"])
        assert api(ka, "list").status_code == 401
        assert api(k2, "list").is_success
        assert key(a, "revoke").is_success
        assert api(k2, "list").status_code == 401
        assert api(kb, "list").is_success
        now[0] += 604800
        assert api(kb, "list").status_code == 401
        assert key(b, "show").json()["expires"] is None
        fresh = auth(key(a, "rotate").json()["key"])
        assert c.post(
            "/api/clear-book", headers=a, json={"cursor": session_data["cursor"]}
        ).is_success
        assert api(fresh, "list").status_code == 401
        new = auth(key(b, "rotate").json()["key"])
        with sqlite3.connect(path) as db:
            db.execute("UPDATE users SET active=0 WHERE name='Beta'")
            db.execute("UPDATE users SET active=1 WHERE name='Beta'")
        assert api(new, "list").status_code == 401
