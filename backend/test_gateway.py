import sqlite3
from uuid import uuid4

from fastapi.testclient import TestClient

from .gateway import bill_prompt, create_app


def test_multiple_screenshots():
    from types import SimpleNamespace

    for n in (0, 1, 2, 50):
        body = SimpleNamespace(today="2026-12-24", categories=[], rules=[], images=["img"] * n)
        prompt = bill_prompt(body)
        assert ("不得仅凭金额相同合并" in prompt) == (n > 1)
        assert ("无法确认时分别保留" in prompt) == (n > 1)



def test_usage_and_retention(tmp_path):
    path = tmp_path / "ai.db"
    now = [1800000000]
    admin = {"Authorization": "Bearer admin"}
    cloud = {"Authorization": "Bearer abc"}
    local = {"deviceKey": str(uuid4()), "name": "日常", "localId": str(uuid4())}
    other = {**local, "localId": str(uuid4())}

    def identity(auth):
        return {
            "id": auth[7:],
            "name": "Cloud",
            "admin": auth == admin["Authorization"],
        }

    def model(body):
        return [{"amount": "1.00", "note": "private-note"}]

    with TestClient(create_app(path, identity, model, lambda: now[0])) as c:

        def parse(who=local, n=0, headers=None):
            data = dict(
                **who, round=str(uuid4()), categories=[], rules=[], today="2026-12-24"
            )
            if n:
                data.update(images=["data:image/jpeg;base64,/9j/"] * n)
            else:
                data.update(text="private-source")
            return c.post("/api/bills", headers=headers, json=data)

        def report():
            return c.post("/api/admin", headers=admin).json()["calls"]

        def block(scope, target, disabled=True):
            assert c.post(
                "/api/admin/state",
                headers=admin,
                json={"scope": scope, "target": target, "disabled": disabled},
            ).is_success

        assert c.get("/").status_code == 404
        assert c.post("/api/admin", headers=cloud).status_code == 403
        assert parse(n=51).status_code == 422
        assert parse(n=50).is_success
        assert parse(other, 50).is_success
        assert parse(n=1).status_code == 429
        for i in range(28):
            assert parse().is_success
        assert parse(other).status_code == 429
        assert parse(headers=cloud).is_success
        call = report()[0]
        assert "private-" not in str(report())
        assert call["owner"] == "cloud:abc"
        now[0] += 86400
        assert all(r["expires"] is None for r in report())
        for scope, target in [
            ("device", call["device"]),
            ("service", "text"),
            ("account", "cloud:abc"),
            ("global", "all"),
        ]:
            block(scope, target)
            assert parse(headers=cloud).status_code == 403
            block(scope, target, False)
        assert parse().is_success and parse(other).is_success
        block("global", "all")
        assert c.post("/api/clear", json=local).json() == {"deleted": 1}
        with sqlite3.connect(str(path) + ".temporary.sqlite") as db:
            assert db.execute("SELECT count(*) FROM payload").fetchone()[0] == 1
        assert c.post("/api/clear", json=local).json() == {"deleted": 0}

def test_recovery_and_prompt_access(tmp_path):
    def identify(auth):
        return {"id":auth[7:],"name":"test","admin":auth=="Bearer root"}
    now=[1800000000]
    with TestClient(create_app(tmp_path/"logs.db",identify,lambda b:[{"amount":"3.00"}],lambda:now[0])) as c:
        user={"Authorization":"Bearer user"}
        root={"Authorization":"Bearer root"}
        rid=str(uuid4())
        base=dict(deviceKey=str(uuid4()),round=rid)
        assert c.post("/api/bills",json=dict(**base,text="secret-note",categories=[],rules=[],today="2026-12-25"),headers=user).is_success
        data=dict(**base,service="text")
        assert c.post("/api/result",json=data,headers=root).status_code==404
        assert c.post("/api/result",json=data,headers=user).json()["rows"][0]["amount"]=="3.00"
        info=c.post("/api/admin",headers=root).json()
        assert len(info["calls"])==1 and "secret-note" not in str(info["logs"])
        blocks=info["prompts"]["text"]
        blocks["任务"]="custom"
        change=dict(service="text",blocks=blocks)
        assert c.post("/api/admin/prompts",json=change,headers=user).status_code==403
        assert c.post("/api/admin/prompts",json=change,headers=root).is_success
        assert c.post("/api/admin",headers=root).json()["prompts"]["text"]==blocks
        log=dict(**base,stage="upload",code="network",elapsed=123,frames=["secret-note","main.dart:23"])
        assert c.post("/api/diagnostic",json=log).status_code==401
        assert c.post("/api/diagnostic",json=log,headers=user).is_success
        assert c.post("/api/admin",headers=root).json()["logs"][0]["frames"]=="main.dart:23"
        assert c.post("/manage/products").status_code==401
        c.cookies.set("ai_admin","user")
        assert c.post("/manage/products").status_code==403
        c.cookies.set("ai_admin","root")
        assert c.post("/manage/products").json()["products"][0]["accounts"]==1
        people=c.post("/manage/keepaccounts2/accounts").json()["accounts"]
        assert people[0]["today"]==[1,0] and "logs" not in people[0]
        for owner,num in [("cloud:user",1),("cloud:root",0)]:
            details=c.post("/manage/keepaccounts2/details",json={"owner":owner}).json()
            assert len(details["calls"])==num and len(details["logs"])==2*num
        assert c.post("/api/keepaccounts2/result",json=data,headers=user).is_success
        assert c.post("/manage/state",json=dict(scope="product",target="keepaccounts2",disabled=True)).is_success
        assert c.post("/api/keepaccounts2/bills",json=dict(**base,text="a",categories=[],rules=[],today="2026-12-25"),headers=user).status_code==403
        now[0]+=86400
        assert c.post("/api/result",json=data,headers=user).status_code==404
