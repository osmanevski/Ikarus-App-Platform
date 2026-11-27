"""Şema dosyası (`_sema.json`): seçenek renkleri ve adlı görünümler API'de."""
import json

from conftest import H
from defter import koleksiyon as kol
from defter import koleksiyon_sema as ks
from test_koleksiyon import ROOT, client, migrated

FILM = {
    "surum": 1,
    "alanlar": {
        "durum": {"secenekler": [{"ad": "İzlenecek", "renk": "yellow"}, {"ad": "İzlendi", "renk": "green"}]},
        "platformlar": {"secenekler": [{"ad": "MUBI", "renk": "orange"}, {"ad": "Netflix", "renk": "mor"}]},
        "yok": {"secenekler": [{"ad": "x", "renk": "red"}]},
    },
    "gorunumler": [
        {"ad": "İzlenecek", "duzen": "tablo", "alanlar": ["yil", "platformlar", "bilinmeyen"],
         "suzgec": {"hepsi": [{"alan": "durum", "esit": "İzlenecek"}]},
         "siralama": [{"alan": "izleme_listesi_tarihi", "yon": "azalan"}]},
        {"ad": "Platformlara Göre", "duzen": "pano", "alanlar": ["title", "yil"],
         "grupla": "platformlar", "bos_gruplari_gizle": True},
        {"ad": "Yanlış pano", "duzen": "pano", "grupla": "yil"},
        {"ad": "Zaman", "duzen": "zaman", "zaman": {"baslangic": "yil"}},
        {"ad": "Galeri", "duzen": "galeri"},
        {"ad": "İzlenecek", "duzen": "tablo"},
    ],
}


def test_parse_views_and_colors():
    sema = ks.parse(kol.SCHEMAS["filmler"], json.dumps(FILM))
    assert sema["options"]["durum"] == [("İzlenecek", "yellow"), ("İzlendi", "green")]
    assert sema["options"]["platformlar"][1] == ("Netflix", "default")    # bilinmeyen renk
    assert "yok" not in sema["options"]
    names = [(v["id"], v["name"], v["layout"]) for v in sema["views"]]
    # zaman çizelgesi tarih olmayan alanla düşer; galeri düzeni yok; aynı ad ayrı kimlik alır
    assert names == [("izlenecek", "İzlenecek", "table"), ("platformlara-gore", "Platformlara Göre", "board"),
                     ("yanlis-pano", "Yanlış pano", "table"), ("izlenecek-2", "İzlenecek", "table")]
    v = sema["views"][0]
    assert v["properties"] == ["title", "yil", "platformlar"]
    assert v["filter"] == {"match": "all", "rules": [{"field": "durum", "op": "is", "value": "İzlenecek"}]}
    assert v["sort"] == [{"field": "izleme_listesi_tarihi", "dir": "desc"}]
    b = sema["views"][1]
    assert b["group_by"] == "platformlar" and b["hide_empty_groups"] is True


def test_timeline_and_any_filter():
    sema = ks.parse(kol.SCHEMAS["kitaplar"], json.dumps({"gorunumler": [
        {"ad": "Plan", "duzen": "zaman", "zaman": {"baslangic": "tarih", "bitis": "tarih_bitis"},
         "siralama": [{"alan": "tarih"}]},
        {"ad": "Biten", "duzen": "tablo", "suzgec": {"herhangi": [
            {"alan": "durum", "esit": "Okundu"}, {"alan": "durum", "esit": "Puanlandı"}, {"alan": "dil", "bos": True}]}},
    ]}))
    plan, biten = sema["views"]
    assert plan["layout"] == "timeline" and plan["timeline"] == {"start": "tarih", "end": "tarih_bitis"}
    assert plan["sort"] == [{"field": "tarih", "dir": "asc"}]
    assert biten["filter"]["match"] == "any"
    assert biten["filter"]["rules"][2] == {"field": "dil", "op": "empty", "value": None}


def test_broken_file_means_no_views():
    assert ks.parse(kol.SCHEMAS["filmler"], "{bozuk") == {"options": {}, "views": []}
    assert ks.parse(kol.SCHEMAS["filmler"], "[]") == {"options": {}, "views": []}


def test_api_serves_views_and_colors(tmp_path):
    vault = migrated(tmp_path)
    with client(tmp_path, vault) as c:
        col = c.get("/v1/collections/filmler", headers=H).json()
        assert col["views"] == []                                   # şema dosyası yok
        (vault / ROOT / "Filmler" / ks.FILE).write_text(json.dumps(FILM, ensure_ascii=False), encoding="utf-8")
        col = c.get("/v1/collections/filmler", headers=H).json()
        assert [v["name"] for v in col["views"]][:2] == ["İzlenecek", "Platformlara Göre"]
        durum = next(f for f in col["schema"] if f["key"] == "durum")
        assert durum["colors"] == {"İzlenecek": "yellow", "İzlendi": "green"}
        plat = next(f for f in col["schema"] if f["key"] == "platformlar")
        assert plat["options"][:2] == ["MUBI", "Netflix"]           # Notion sırası önce
        assert "colors" not in next(f for f in col["schema"] if f["key"] == "yonetmen")
        # şema dosyası kayıt sayılmaz
        assert all(i["title"] != "_sema" for i in col["items"])
