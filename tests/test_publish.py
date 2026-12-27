import hashlib
import json

import pytest

from deploy.publish_android import publish


def test_release_retention(tmp_path):
    folder = tmp_path / "download"
    folder.mkdir()
    other = folder / "other.apk"
    other.write_bytes(b"other")
    apk = tmp_path / "build.apk"
    page = tmp_path / "page.html"
    for i in range(12):
        version = f"1.0.{i}"
        apk.write_bytes(version.encode())
        page.write_text(f"/download/xiaolan-{version}.apk")
        publish(
            tmp_path,
            apk,
            version,
            i + 2,
            hashlib.sha256(apk.read_bytes()).hexdigest(),
            "notes",
            page,
        )
    assert {p.name for p in folder.glob("xiaolan-*.apk")} == {
        f"xiaolan-1.0.{i}.apk" for i in range(2, 12)
    }
    assert other.read_bytes() == b"other"
    page.write_text("/download/xiaolan-1.0.12.apk")
    with pytest.raises(ValueError):
        publish(tmp_path, apk, "1.0.12", 14, "0" * 64, "notes", page)
    assert json.loads((folder / "latest.json").read_text())["version"] == "1.0.11"
    assert (tmp_path / "index.html").read_text().endswith("1.0.11.apk")
