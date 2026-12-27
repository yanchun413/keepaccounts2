import socket
import subprocess
import threading
from time import sleep

import uvicorn
from fastapi.testclient import TestClient

from .main import ROOT, create_app


def test_mini_cloud_round_trip(tmp_path, monkeypatch):
    monkeypatch.setenv("XL_KEY_SECRET", "x" * 64)
    inbox = {}
    app = create_app(
        tmp_path / "mini.sqlite", lambda addr, code: inbox.update(code=code)
    )
    with TestClient(app) as c:
        email = "cloud@example.org"
        c.post("/api/code", json={"email": email})
        assert c.post(
            "/api/verify",
            json={
                "email": email,
                "code": inbox["code"],
                "name": "CloudTester",
                "password": "local-test-only",
            },
        ).is_success
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        server = uvicorn.Server(
            uvicorn.Config(app, log_level="error", access_log=False)
        )
        worker = threading.Thread(
            target=server.run, kwargs={"sockets": [sock]}, daemon=True
        )
        worker.start()
        try:
            for _ in range(100):
                if server.started:
                    break
                sleep(0.05)
            assert server.started
            subprocess.run(
                [
                    "node",
                    str(ROOT / "tests/cloud-client.cjs"),
                    f"http://127.0.0.1:{sock.getsockname()[1]}",
                ],
                check=True,
                timeout=30,
            )
        finally:
            server.should_exit = True
            worker.join(timeout=5)
