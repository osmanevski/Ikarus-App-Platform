"""v1.8: fotoğrafın aslı Drive'da (Osman, 20 Kas). Sunucuda önizleme, gelen kutusu, önbellek."""
import json
import subprocess
import time
from pathlib import Path

from conftest import H, uid
from test_notes import nc, vault_dir  # noqa: F401

from defter.config import photo_store_from
from defter.db import Database
from defter.foto import LocalDrive, PhotoStore, RcloneDrive

JPG = b"\xff\xd8\xff\xe0" + b"1" * 4096
THUMB = b"\xff\xd8\xff\xe0" + b"t" * 64


def store(tmp_path, drive=None, **kw) -> PhotoStore:
    db = Database(tmp_path / "d.sqlite3")
    c = db.connect()
    try:
        c.execute("CREATE TABLE IF NOT EXISTS entries (id TEXT PRIMARY KEY, day TEXT, deleted_at TEXT)")
        c.commit()
    finally:
        c.close()
    return PhotoStore(db, tmp_path / "foto", drive=drive, thumbs=tmp_path / "on", cache=tmp_path / "bel", **kw)


def put_tmp(tmp_path, data, name):
    p = tmp_path / name
    p.write_bytes(data)
    return p


def wait_uploaded(s: PhotoStore, pid: str, timeout=5.0):
    end = time.time() + timeout
    while time.time() < end:
        with s.db.read() as c:
            st = c.execute("SELECT drive_state FROM photos WHERE id=?", (pid,)).fetchone()[0]
        if st == "uploaded":
            return
        time.sleep(0.05)
    raise AssertionError("Drive'a yüklenmedi")


def test_original_goes_to_drive_thumb_stays(tmp_path):
    drive = LocalDrive(tmp_path / "drive")
    s = store(tmp_path, drive)
    pid = uid()
    s.add({"id": pid, "day": "2026-11-20"}, put_tmp(tmp_path, JPG, "a.part"), put_tmp(tmp_path, THUMB, "a.th"))
    wait_uploaded(s, pid)
    assert (tmp_path / "drive" / "2026" / "11" / f"{pid}.jpg").read_bytes() == JPG
    assert not (tmp_path / "foto" / "2026" / "11" / f"{pid}.jpg").exists()   # gelen kutusu boşaldı
    assert (tmp_path / "bel" / f"{pid}.jpg").read_bytes() == JPG                # yeni foto önbellekte
    small = s.file(pid, small=True)
    assert small.path.read_bytes() == THUMB and small.media_type == "image/jpeg"
    full = s.file(pid)
    assert full.path.parent == tmp_path / "bel" and full.path.read_bytes() == JPG
    # Önbellekten düşerse Drive'dan yeniden iner
    full.path.unlink()
    assert s.file(pid).path.read_bytes() == JPG


def test_without_thumb_small_falls_back_to_full(tmp_path):
    s = store(tmp_path, LocalDrive(tmp_path / "drive"))
    pid = uid()
    s.add({"id": pid, "day": "2026-11-20"}, put_tmp(tmp_path, JPG, "a.part"))
    wait_uploaded(s, pid)
    assert s.file(pid, small=True).path.read_bytes() == JPG


def test_failed_upload_keeps_inbox_and_retries(tmp_path):
    calls = {"fail": True}

    def runner(cmd):
        if calls["fail"]:
            return subprocess.CompletedProcess(cmd, 1, "", "ağ yok")
        if cmd[1] == "copyto":
            return subprocess.CompletedProcess(cmd, 0, "", "")
        return subprocess.CompletedProcess(cmd, 0, json.dumps([{"Name": NAME[0], "Size": len(JPG), "ID": "drv1"}]), "")

    NAME = [""]
    drive = RcloneDrive("gdrive", "OsmanOS/Foto", runner=runner)
    s = store(tmp_path, drive)
    pid = uid()
    NAME[0] = f"{pid}.jpg"
    s.add({"id": pid, "day": "2026-11-20"}, put_tmp(tmp_path, JPG, "a.part"))
    s._worker.join(5)
    with s.db.read() as c:
        r = c.execute("SELECT drive_state, drive_error FROM photos WHERE id=?", (pid,)).fetchone()
    assert r["drive_state"] == "failed" and "ağ yok" in r["drive_error"]
    assert (tmp_path / "foto" / "2026" / "11" / f"{pid}.jpg").exists()      # kaybolmadı
    assert s.file(pid).path.read_bytes() == JPG                               # hâlâ gösterilir
    calls["fail"] = False
    assert s.upload_pending() == 1
    with s.db.read() as c:
        r = c.execute("SELECT drive_state, drive_id, drive_ref FROM photos WHERE id=?", (pid,)).fetchone()
    assert r["drive_state"] == "uploaded" and r["drive_id"] == "drv1"
    assert r["drive_ref"] == f"gdrive:OsmanOS/Foto/2026/11/{pid}.jpg"


def test_size_mismatch_is_not_uploaded(tmp_path):
    def runner(cmd):
        if cmd[1] == "lsjson":
            return subprocess.CompletedProcess(cmd, 0, json.dumps([{"Name": "x", "Size": 1}]), "")
        return subprocess.CompletedProcess(cmd, 0, "", "")
    s = store(tmp_path, RcloneDrive("gdrive", "OsmanOS/Foto", runner=runner))
    pid = uid()
    s.add({"id": pid, "day": "2026-11-20"}, put_tmp(tmp_path, JPG, "a.part"))
    s._worker.join(5)
    with s.db.read() as c:
        assert c.execute("SELECT drive_state FROM photos WHERE id=?", (pid,)).fetchone()[0] == "failed"
    assert (tmp_path / "foto" / "2026" / "11" / f"{pid}.jpg").exists()


def test_cache_is_bounded(tmp_path):
    s = store(tmp_path, LocalDrive(tmp_path / "drive"), cache_limit=len(JPG) * 2 + 10)
    ids = [uid() for _ in range(4)]
    for i, pid in enumerate(ids):
        s.add({"id": pid, "day": "2026-11-20"}, put_tmp(tmp_path, JPG, f"{i}.part"))
        wait_uploaded(s, pid)
    for pid in ids:
        s.file(pid)
    assert len(list((tmp_path / "bel").glob("*.jpg"))) <= 2


def test_photo_store_follows_audio_store(tmp_path):
    assert photo_store_from("rclone:gdrive:OsmanOS/Ses", tmp_path) == "rclone:gdrive:OsmanOS/Foto"
    assert photo_store_from(f"local:{tmp_path}/x", tmp_path).startswith("local:")


def test_api_thumb_roundtrip(nc):
    pid = uid()
    r = nc.post("/v1/photos", headers=H, data={"meta": json.dumps({"id": pid, "day": "2026-11-20"})},
                files={"photo": ("a.jpg", JPG, "image/jpeg"), "thumb": ("a-k.jpg", THUMB, "image/jpeg")})
    assert r.status_code == 201, r.text
    assert nc.get(f"/v1/photos/{pid}?boyut=kucuk", headers=H).content == THUMB
    assert nc.get(f"/v1/photos/{pid}", headers=H).content == JPG
