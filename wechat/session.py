"""One process, one ordered worker. Store only encrypted identifiers and payloads."""

import hashlib
import json
import sqlite3
import threading
import time

from cryptography.fernet import Fernet


def digest(value):
    return hashlib.sha256(value.encode()).hexdigest()


class Store:
    def __init__(self, path, key):
        self.lock = threading.RLock()
        self.db = sqlite3.connect(path, check_same_thread=False)
        self.box = Fernet(key)
        self.db.executescript("""
          PRAGMA secure_delete=ON;
          CREATE TABLE IF NOT EXISTS kv(k TEXT PRIMARY KEY, data BLOB, expires INTEGER);
          CREATE TABLE IF NOT EXISTS jobs(mid TEXT PRIMARY KEY, data BLOB, reply BLOB,
            created INTEGER, tries INTEGER DEFAULT 0, due INTEGER DEFAULT 0);
        """)

    def pack(self, value):
        return self.box.encrypt(json.dumps(value, ensure_ascii=False).encode())

    def unpack(self, value):
        return json.loads(self.box.decrypt(value))

    def get(self, key, default=None):
        with self.lock:
            row = self.db.execute(
                "SELECT data FROM kv WHERE k=? AND expires>?", (key, time.time())
            ).fetchone()
            return self.unpack(row[0]) if row else default

    def put(self, key, value, ttl=600):
        with self.lock, self.db:
            if value is None:
                self.db.execute("DELETE FROM kv WHERE k=?", (key,))
            else:
                self.db.execute(
                    "REPLACE INTO kv VALUES(?,?,?)",
                    (key, self.pack(value), time.time() + ttl),
                )

    def sweep(self):
        with self.lock, self.db:
            now = time.time()
            self.db.execute("DELETE FROM kv WHERE expires<=?", (now,))
            self.db.execute(
                "UPDATE jobs SET data=NULL,reply=NULL WHERE data IS NOT NULL AND created<?",
                (now - 1800,),
            )
            self.db.execute("DELETE FROM jobs WHERE created<?", (now - 4 * 86400,))

    def enqueue(self, msg):
        with self.lock, self.db:
            self.db.execute(
                "INSERT OR IGNORE INTO jobs(mid,data,created) VALUES(?,?,?)",
                (digest(msg["msgid"]), self.pack(msg), time.time()),
            )

    def next(self):
        with self.lock:
            return self.db.execute(
                """SELECT mid,data,reply,tries FROM jobs
                WHERE data IS NOT NULL AND due<=? ORDER BY rowid LIMIT 1""",
                (time.time(),),
            ).fetchone()

    def update(self, mid, reply=None, retry=0):
        with self.lock, self.db:
            if reply:
                self.db.execute(
                    "UPDATE jobs SET reply=? WHERE mid=?", (self.pack(reply), mid)
                )
            elif 0 < retry < 5:
                self.db.execute(
                    "UPDATE jobs SET tries=?,due=? WHERE mid=?",
                    (retry, time.time() + 2**retry, mid),
                )
            else:
                self.db.execute(
                    "UPDATE jobs SET data=NULL,reply=NULL WHERE mid=?", (mid,)
                )
