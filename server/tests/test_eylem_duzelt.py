"""22 Kas: koleksiyon kartı alanı görünen adıyla yazsa da kaydedilir; düzeltme kartı gerçek kayda bağlanır."""
from defter import eylem
from defter import koleksiyon as kol


def test_field_accepts_label():
    s = kol.SCHEMAS["filmler"]
    assert s.field("Durum").key == "durum"
    assert s.field("Yıl").key == "yil"
    assert s.field("Puanım").key == "puan"
    assert s.field("yok-boyle") is None
    assert kol.clean_data(s, {"Durum": "İzlendi", "Yıl": "2023"}) == {"durum": "İzlendi", "yil": 2023}


def test_add_card_maps_labels_and_drops_unknown():
    _, acts = eylem.extract('Hazır.\n```ikarus-eylem\n{"kind":"collection_add","collection":"filmler",'
                            '"title":"Atatürk 1881 - 1919 (I)","fields":{"Durum":"İzlendi","Yıl":2023,"Uydurma":"x"}}\n```')
    assert acts[0]["fields"] == {"durum": "İzlendi", "yil": "2023"}


def test_edit_card_resolves_record_and_changes():
    _, acts = eylem.extract('```ikarus-eylem\n[{"kind":"collection_edit","collection":"filmler","title":"dehşet bey",'
                            '"fields":{"Yıl":"2025","yonetmen":"Mehmet Ada Öztekin"}},'
                            '{"kind":"collection_edit","collection":"filmler","title":"Olmayan Film","fields":{"yil":"1"}}]\n```')
    items = [{"ref": "kol:filmler:1", "title": "Dehşet Bey", "fields": {"Yıl": None, "Yönetmen": "", "Puanım (10)": 4}}]
    out, notes = eylem.resolve_edits(acts, lambda key: {"items": items})
    assert len(out) == 1 and out[0]["ref"] == "kol:filmler:1"
    assert {c["key"]: (c["from"], c["to"]) for c in out[0]["changes"]} == {
        "yil": ("", "2025"), "yonetmen": ("", "Mehmet Ada Öztekin")}
    assert "Olmayan Film" in notes[0] and "bulunamadı" in notes[0]


def test_edit_card_without_changes_is_dropped():
    _, acts = eylem.extract('```ikarus-eylem\n{"kind":"collection_edit","collection":"filmler","title":"X"}\n```')
    assert acts == []


def test_prompt_lists_real_fields():
    p = eylem.prompt(__import__("datetime").datetime(2026, 11, 22), "2026-11-22")
    assert "yil (Yıl, sayı)" in p and "collection_edit" in p and "[Kart:" in p


def test_card_results_from_history():
    from defter.engine import card_results
    h = [{"role": "user", "text": "ekle"},
         {"role": "assistant", "text": "Hazırladım.\n[Kart: collection_add · Atatürk — HATA: bilinmeyen alan: 'Durum']"}]
    assert card_results(h) == ["[Kart: collection_add · Atatürk — HATA: bilinmeyen alan: 'Durum']"]
