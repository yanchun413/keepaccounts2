import sqlite3
from uuid import uuid4

import pytest
from fastapi.testclient import TestClient

from .main import create_app


@pytest.fixture()
def service(tmp_path):
    inbox = {}
    db = tmp_path / 'test.sqlite'
    with TestClient(create_app(db, lambda address, code: inbox.update({address: code}))) as c:
        def register(name):
            email = name + '@example.org'
            assert c.post('/api/code',json={'email':email}).status_code==200
            session = c.post('/api/verify',json=dict(name=name,password='demo-test-only',
                             email=email,code=inbox[email.lower()]))
            assert session.status_code==200, session.text
            return {'Authorization':'Bearer '+session.json()['token']}
        yield c, register, db


def row(**fields):
    return {**dict(id=str(uuid4()), stamp=101, op=str(uuid4()), cents=1001,
                  note='咖啡', kind='支出', time='2026-12-24 00:00:00'), **fields}


def test_only_cloud(service):
    c,register,db=service
    assert c.post('/api/sync',json={}).status_code==401
    a=register('Alpha')
    assert c.get('/manage',headers=a).status_code==403
    assert c.post('/api/sync',headers=a,json={'user_id':'other'}).status_code==422
    assert c.post('/api/logout',headers=a).is_success
    assert c.post('/api/sync',headers=a,json={}).status_code==401


def test_device_merge_isolation_and_retry(service):
    c,register,db=service
    a,b=register('Alpha'),register('Bravo')
    phone=c.post('/api/login',json=dict(name='aLPHA',password='demo-test-only')).json()
    other={'Authorization':'Bearer '+phone['token']}
    def sync(h,entries=None,cursor=0):
        r=c.post('/api/sync',headers=h,json=dict(entries=entries or [],cursor=cursor))
        assert r.status_code==200,r.text
        return r.json()
    one,two=row(),row()
    first=sync(a,[one])
    assert sync(a,[one])['cursor']==first['cursor']
    assert len(sync(other,[two])['entries'])==2
    assert sync(b)['entries']==[]
    tomb=row(id=one['id'],stamp=999,deleted=True)
    latest=sync(a,[tomb])
    assert sync(other,[one],latest['cursor'])['entries'][0]['deleted']
    assert not sync(other,[row(id=one['id'],stamp=1001)],latest['cursor'])['entries'][0]['deleted']


def test_prefs_roundtrip(service):
    c,register,_=service
    a,b=register('Alpha'),register('Bravo')
    prefs=dict(checkAll=True,icons={'咖啡':'☕'},categories=['咖啡'],rules=[dict(word='拿铁',category='咖啡',enabled=True)],stamp=1,op=str(uuid4()))
    assert c.post('/api/sync',headers=a,json={'prefs':prefs}).json()['prefs']==prefs
    assert c.post('/api/sync',headers=b,json={}).json()['prefs']['rules']==[]
    legacy = {**prefs, 'op':str(uuid4()),'stamp':2}
    del legacy['icons']
    assert c.post('/api/sync',headers=a,json={'prefs':legacy}).json()['prefs']['icons']==prefs['icons']
    assert c.post('/api/sync',headers=b,json={}).json()['prefs'].get('icons',{})=={}
    invalid=row(imageRound=str(uuid4()),textRound=str(uuid4()))
    assert c.post('/api/sync',headers=a,json={'entries':[row(),invalid]}).status_code==422
    assert c.post('/api/sync',headers=a,json={}).json()['entries']==[]


def test_disabled_account(service):
    c,register,path=service
    a=register('Alpha')
    with sqlite3.connect(path) as db:
        db.execute("UPDATE users SET active=0")
    assert c.post('/api/sync',headers=a,json={'entries':[row()]}).status_code==401




def test_pwa_identity_and_grouped_limits(service):
    c, register, _ = service
    a = register("SkyBlue")
    c.base_url = "https://testserver"
    res = c.post("/api/pwa/login", json=dict(name="SkyBlue", password="demo-test-only"))
    assert "HttpOnly" in res.headers["set-cookie"] and "token" not in res.json()
    h = {"X-Book": res.json()["id"]}
    url = "/api/pwa/sync"
    assert c.post(url, headers={"X-Book":str(uuid4())}, json={"entries":[row()]}).status_code == 403
    assert not c.post("/api/sync", headers=a, json={}).json()["entries"]
    prefs = dict(stamp=12, op=str(uuid4()), nickname="蓝 🌻", theme="mint",
                 categories=["出行"], icons={"出行":"🚲"},
                 rules=[dict(word=",".join(map(str, range(300))), category="出行")])
    r = c.post(url, headers=h, json=dict(prefs=prefs, grouped=True, entries=[row()]))
    assert r.status_code == 200 and len(r.json()["prefs"]["rules"]) == 1
    prefs["rules"][0]["word"] += ",300"
    assert c.post(url, headers=h, json=dict(prefs=prefs)).status_code == 422
    result = c.post("/api/sync", headers=a, json={"grouped":True}).json()
    assert result["prefs"]["nickname"] == "蓝 🌻" and len(result["entries"]) == 1
    assert c.post("/api/pwa/logout", headers=h).status_code == 200
    assert c.post(url, headers=h, json={}).status_code == 401
