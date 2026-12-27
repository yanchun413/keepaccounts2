"""WeCom callback authentication. No business actions are accepted via XML."""

import base64
import hashlib
import hmac
import time

from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
from cryptography.hazmat.primitives.padding import PKCS7
from defusedxml.ElementTree import fromstring


def decrypt(config, signature, timestamp, nonce, encrypted):
    if abs(time.time() - int(timestamp)) > 300 or not nonce or not encrypted:
        raise ValueError()
    parts = [config["TOKEN"], timestamp, nonce, encrypted]
    expected = hashlib.sha1("".join(sorted(parts)).encode()).hexdigest()
    if not hmac.compare_digest(expected, signature):
        raise ValueError()
    key = base64.b64decode(config["AES_KEY"] + "=", validate=True)
    if len(key) != 32:
        raise ValueError()
    cipher = Cipher(algorithms.AES(key), modes.CBC(key[:16])).decryptor()
    data = cipher.update(base64.b64decode(encrypted, validate=True)) + cipher.finalize()
    pad = PKCS7(256).unpadder()
    raw = pad.update(data) + pad.finalize()
    end = 20 + int.from_bytes(raw[16:20], "big")
    if end <= 20 or raw[end:] != config["CORP_ID"].encode():
        raise ValueError()
    return raw[20:end].decode()


def event(config, signature, timestamp, nonce, body):
    encrypted = fromstring(body).findtext("Encrypt")
    root = fromstring(decrypt(config, signature, timestamp, nonce, encrypted))
    if (
        root.findtext("ToUserName") != config["CORP_ID"]
        or root.findtext("Event") != "kf_msg_or_event"
        or root.findtext("OpenKfId") != config["KF_ID"]
    ):
        return None
    return root.findtext("Token")
