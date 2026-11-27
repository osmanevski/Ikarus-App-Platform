"""Sessiz bildirim (26 Kas): yeni komut işi kapalı uygulamayı uyandırır."""
import base64
import json
import subprocess

import pytest

from conftest import H
from defter.apns import Apns, der_to_raw
from test_koleksiyon import client, migrated

TOK = "ab" * 32


def _raw_to_der(raw: bytes) -> bytes:
    def i(v: bytes) -> bytes:
        v = v.lstrip(b"\x00") or b"\x00"
        if v[0] & 0x80:
            v = b"\x00" + v
        return b"\x02" + bytes([len(v)]) + v
    body = i(raw[:32]) + i(raw[32:])
    return b"\x30" + bytes([len(body)]) + body


def test_jwt_signature_verifies(tmp_path):
    key = tmp_path / "k.p8"
    pub = tmp_path / "k.pub"
    subprocess.run(["openssl", "genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256",
                    "-out", str(key)], check=True, capture_output=True)
    subprocess.run(["openssl", "pkey", "-in", str(key), "-pubout", "-out", str(pub)], check=True, capture_output=True)
    from defter.db import Database
    a = Apns(Database(tmp_path / "d.db"), env={"DEFTER_APNS_KEY": str(key), "DEFTER_APNS_KEY_ID": "ABC123DEFG", "DEFTER_APNS_TEAM": "TEAM123456"})
    jwt = a._token()
    head, body, sig = jwt.split(".")
    assert json.loads(base64.urlsafe_b64decode(head + "==")) == {"alg": "ES256", "kid": "ABC123DEFG"}
    assert json.loads(base64.urlsafe_b64decode(body + "=="))["iss"] == "TEAM123456"
    raw = base64.urlsafe_b64decode(sig + "==")
    assert len(raw) == 64
    (tmp_path / "sig").write_bytes(_raw_to_der(raw))
    r = subprocess.run(["openssl", "dgst", "-sha256", "-verify", str(pub), "-signature", str(tmp_path / "sig")],
                       input=f"{head}.{body}".encode(), capture_output=True)
    assert r.returncode == 0, r.stdout + r.stderr
    assert a._token() == jwt          # önbellekten


def test_der_to_raw_pads():
    raw = bytes(range(1, 33)) + bytes([0x80] + [0] * 31)
    assert der_to_raw(_raw_to_der(raw)) == raw
    with pytest.raises(ValueError):
        der_to_raw(b"\x02\x01\x00")


class Runner:
    def __init__(self, replies):
        self.replies = list(replies)
        self.configs = []

    def __call__(self, cmd, input=None, capture_output=True, timeout=None):
        if cmd[0] == "openssl":
            return subprocess.CompletedProcess(cmd, 0, _raw_to_der(b"\x01" * 64), b"")
        self.configs.append(input.decode())
        return subprocess.CompletedProcess(cmd, 0, self.replies.pop(0).encode(), b"")


def test_wake_sends_and_forgets(tmp_path):
    from defter.db import Database
    key = tmp_path / "k.p8"
    key.write_text("x")
    run = Runner(["\n200", '{"reason":"Unregistered"}\n410'])
    a = Apns(Database(tmp_path / "d.db"), env={"DEFTER_APNS_KEY": str(key), "DEFTER_APNS_KEY_ID": "K", "DEFTER_APNS_TEAM": "T"}, runner=run)
    a.register(TOK, "sandbox")
    a.register("cd" * 32, "production")
    st = a.wake()
    assert st == {"sent": 1, "failed": 0, "forgotten": 1}
    assert len(a.devices()) == 1
    cfg = run.configs[0]
    assert "apns-push-type: background" in cfg and "content-available" in cfg and "http2" in cfg
    assert any(h in cfg for h in ("api.sandbox.push.apple.com", "api.push.apple.com"))


def test_disabled_without_key(tmp_path):
    from defter.db import Database
    a = Apns(Database(tmp_path / "d.db"), env={})
    a.register(TOK, "sandbox")
    assert not a.enabled and a.wake() == {"sent": 0, "failed": 0, "forgotten": 0}


def test_register_endpoint(tmp_path):
    vault = migrated(tmp_path)
    with client(tmp_path, vault) as c:
        r = c.post("/v1/devices/push", json={"token": TOK.upper(), "ortam": "sandbox"}, headers=H)
        assert r.status_code == 200, r.text
        assert c.app.state.apns.devices() == [(TOK, "sandbox")]
        assert c.post("/v1/devices/push", json={"token": "zz" * 32, "ortam": "sandbox"}, headers=H).status_code == 422
        assert c.post("/v1/devices/push", json={"token": TOK, "ortam": "sandbox"}).status_code == 401
