import json, sys, uuid, math
from datetime import datetime, timedelta, timezone

TZ = timezone(timedelta(hours=3))
# Gün anahtarı yer tutucuları: {D0}=bugün, {D-1}=dün ... Uygulama yüklerken gerçek tarihlere çevirir.
def ts(d, hhmm):
    h, m = map(int, hhmm.split(":"))
    plus = 0
    if h >= 24: h -= 24; plus = 1
    key = d if plus == 0 else d + "+1"
    return "{%s}T%02d:%02d:00+03:00" % (key, h, m)

def uid(s):  # tekrarlanabilir küçük harf UUID
    return str(uuid.uuid5(uuid.NAMESPACE_URL, "defter-demo/" + s))

def mins(a, b):
    ha, ma = map(int, a.split(":")); hb, mb = map(int, b.split(":"))
    return (hb*60+mb) - (ha*60+ma)

PLACES = {
  "ev":     dict(name="Ev", named_by="osman", lat=40.98620, lon=29.02750),
  "iskele": dict(name="Kadıköy İskelesi", named_by="map", lat=40.99250, lon=29.02300),
  "bsk":    dict(name="Beşiktaş İskelesi", named_by="map", lat=41.04100, lon=29.00700),
  "kafe":   dict(name="Köşe Kahve, Beşiktaş", named_by="map", lat=41.04320, lon=29.00580),
  "ofis":   dict(name="Ofis", named_by="osman", lat=41.07900, lon=29.01100),
  "moda":   dict(name="Moda Sahili", named_by="map", lat=40.98100, lon=29.02500),
  "kitapci":dict(name="Kitapçı, Bahariye", named_by="map", lat=40.98900, lon=29.02900),
  "okul":   dict(name="Okul", named_by="osman", lat=41.10500, lon=29.02200),
  "kosu":   dict(name="Fenerbahçe Parkı", named_by="map", lat=40.96950, lon=29.03700),
}
def place(k):
    p = PLACES[k]; return dict(id=uid("place/"+k), name=p["name"], named_by=p["named_by"], lat=p["lat"], lon=p["lon"])

def hav(a, b):
    R=6371000; la1,lo1=map(math.radians,a); la2,lo2=map(math.radians,b)
    x=math.sin((la2-la1)/2)**2+math.cos(la1)*math.cos(la2)*math.sin((lo2-lo1)/2)**2
    return 2*R*math.asin(math.sqrt(x))

def build_day(D, plan, entries, fields):
    timeline=[]; all_entries=[]
    for i, it in enumerate(plan):
        if it[0]=="stay":
            _, k, a, b = it
            timeline.append(dict(type="stay", id=uid(f"{D}/stay/{i}"), start=ts(D,a), end=(ts(D,b) if b else None), place=place(k), entry_ids=[], _a=a, _b=b, _k=k))
        else:
            _, mode, a, b, path = it
            dist = sum(hav(path[j], path[j+1]) for j in range(len(path)-1))
            timeline.append(dict(type="move", id=uid(f"{D}/move/{i}"), start=ts(D,a), end=ts(D,b), mode=mode, distance_m=int(round(dist, -1)), path=path, entry_ids=[], _a=a, _b=b))
    for j, e in enumerate(entries):
        at = e["at"]
        owner = None
        for t in timeline:
            b = t["_b"] or "28:59"
            if mins(t["_a"], at) >= 0 and mins(at, b) > 0: owner = t
        eid = uid(f"{D}/entry/{j}")
        loc_src = PLACES[owner["_k"]] if owner and owner["type"]=="stay" else None
        if owner and owner["type"]=="move":
            mid = owner["path"][len(owner["path"])//2]; loc = dict(lat=mid[0], lon=mid[1], acc=18.0)
        elif loc_src: loc = dict(lat=loc_src["lat"]+0.00012, lon=loc_src["lon"]-0.00009, acc=12.0)
        else: loc = None
        voice = e["kind"]=="voice"
        ent = dict(id=eid, day="{%s}"%D, created_at=ts(D,at), kind=e["kind"],
                   text=None if voice else e["text"],
                   transcript=e.get("text") if voice and e.get("status","done")=="done" else None,
                   transcript_kind="whisper" if voice and e.get("status","done")=="done" else None,
                   status=e.get("status","done") if voice else "done", error=None,
                   duration_s=e.get("dur") if voice else None,
                   audio=dict(state=e.get("audio","uploaded"), drive_id=("demo-drive-"+eid[:8]) if e.get("audio","uploaded")=="uploaded" else None) if voice else dict(state="missing", drive_id=None),
                   location=loc, stay_id=owner["id"] if owner and owner["type"]=="stay" else None)
        if owner: owner["entry_ids"].append(eid)
        all_entries.append(ent)
    # grid: 05:00'ten 48 dilim
    grid=[]; last=None
    for s in range(48):
        m0 = 5*60 + s*30; hh, mm = divmod(m0, 60)
        at = "%02d:%02d"%(hh,mm)
        cover=None
        for t in timeline:
            b = t["_b"] or None
            if mins(t["_a"], at) >= 0 and (b is None or mins(at, b) > 0): cover=t
        slot = ts(D, at)
        if cover is None:
            grid.append(dict(slot=slot, place_id=None, label=None, moving=False))
        elif cover["type"]=="stay":
            if cover["_b"] is None and mins(at, fields.pop("_now", "23:40") if False else "23:40") <= 0:
                grid.append(dict(slot=slot, place_id=None, label=None, moving=False)); continue
            last = cover; grid.append(dict(slot=slot, place_id=cover["place"]["id"], label=cover["place"]["name"], moving=False))
        else:
            grid.append(dict(slot=slot, place_id=None, label=None, moving=True))
    for t in timeline:
        t.pop("_a"); t.pop("_b"); t.pop("_k", None)
    yer = []
    for t in timeline:
        if t["type"]=="stay" and t["place"]["name"] not in yer: yer.append(t["place"]["name"])
    f = dict(ozet=fields.get("ozet"), kisiler=fields.get("kisiler", []), yerler=yer, etiketler=fields.get("etiketler", []))
    return dict(day="{%s}"%D, entries=all_entries, timeline=timeline, grid=grid, fields=f)

EV=(40.98620,29.02750)
D0 = build_day("D0", [
  ("stay","ev","05:00","08:12"),
  ("move","walking","08:12","08:31",[[40.98620,29.02750],[40.98780,29.02690],[40.98950,29.02610],[40.99120,29.02430],[40.99250,29.02300]]),
  ("stay","iskele","08:31","08:45"),
  ("move","unknown","08:45","09:05",[[40.99250,29.02300],[40.99900,29.01600],[41.01200,29.00900],[41.02600,29.00500],[41.04100,29.00700]]),
  ("move","walking","09:05","09:12",[[41.04100,29.00700],[41.04210,29.00650],[41.04320,29.00580]]),
  ("stay","kafe","09:12","10:20"),
  ("move","automotive","10:20","10:46",[[41.04320,29.00580],[41.05000,29.00800],[41.06200,29.01200],[41.07100,29.01300],[41.07900,29.01100]]),
  ("stay","ofis","10:46","18:32"),
  ("move","automotive","18:32","19:14",[[41.07900,29.01100],[41.06500,29.02000],[41.04500,29.03400],[41.03000,29.04000],[41.00500,29.03500],[40.99300,29.02800]]),
  ("move","walking","19:14","19:26",[[40.99300,29.02800],[40.98700,29.02600],[40.98100,29.02500]]),
  ("stay","moda","19:26","20:08"),
  ("move","walking","20:08","20:19",[[40.98100,29.02500],[40.98400,29.02600],[40.98620,29.02750]]),
  ("stay","ev","20:19",None),
], [
  dict(kind="voice", at="08:22", dur=38.4, text="Sabah yürüyüşü. Hava serin ama güzel, Moda'dan iskeleye inerken martılar her zamanki gibi gürültülü. Vapurda okumak için kitabı yine evde unuttum, bari bugünü sesle tutayım."),
  dict(kind="voice", at="09:41", dur=72.0, text="Kafedeyim. Defter fikri netleşti: Notion'daki her şeyi tek bir yerde, kendi sunucumda tutmak. Konum kendiliğinden işlesin, ben sadece konuşayım. Akşam bunu İkarus'la planlamak lazım, özellikle ses kayıtlarının Drive'a nasıl gideceğini."),
  dict(kind="text", at="13:05", text="Öğle yemeği Ali'yle. Defter'in konum kısmını anlattım; en çok \"burada değildim\" düzeltmesini sevdi."),
  dict(kind="voice", at="19:38", dur=55.2, text="Moda sahilindeyim, güneş çoktan battı ama ışıklar suya vuruyor. Gün uzundu, ofiste toplantılar bitmek bilmedi. Bu akşam erken yatıp yarın sabah koşuya çıkmak istiyorum."),
  dict(kind="voice", at="22:10", dur=24.6, status="transcribing", audio="local"),
], dict(ozet="Kadıköy'den vapurla Beşiktaş'a geçildi; kafede Defter fikri netleşti, ofiste uzun bir gün, akşam Moda sahilinde yürüyüş.", kisiler=["Ali"], etiketler=["defter","vapur","iş"]))

D1 = build_day("D-1", [
  ("stay","ev","05:00","07:40"),
  ("move","running","07:40","08:25",[[40.98620,29.02750],[40.98000,29.03000],[40.97300,29.03400],[40.96950,29.03700],[40.97500,29.03300],[40.98620,29.02750]]),
  ("stay","ev","08:25","11:30"),
  ("move","walking","11:30","11:42",[[40.98620,29.02750],[40.98760,29.02840],[40.98900,29.02900]]),
  ("stay","kitapci","11:42","12:40"),
  ("move","walking","12:40","12:52",[[40.98900,29.02900],[40.98760,29.02840],[40.98620,29.02750]]),
  ("stay","ev","12:52","24:30"),
], [
  dict(kind="voice", at="08:30", dur=31.0, text="Fenerbahçe'ye kadar koştum, dönüşte bacaklar biraz ağırdı ama kafam açıldı. Haftada üç gün hedefini tutturuyorum."),
  dict(kind="text", at="12:15", text="Bahariye'deki kitapçıda Tanpınar'ın Huzur'unun yeni baskısını buldum. Aldım."),
  dict(kind="voice", at="23:50", dur=46.3, text="Akşam Huzur'a başladım. İstanbul'u bu kadar yavaş anlatan başka kimse yok. Yarın vapurda devam ederim."),
], dict(ozet="Sabah koşusu, Bahariye'de kitapçı, akşam okuma.", kisiler=[], etiketler=["koşu","kitap"]))

D2 = build_day("D-2", [
  ("stay","ev","05:00","08:05"),
  ("move","automotive","08:05","08:55",[[40.98620,29.02750],[41.00500,29.03500],[41.04500,29.03400],[41.07500,29.02500],[41.10500,29.02200]]),
  ("stay","okul","08:55","16:10"),
  ("move","automotive","16:10","17:05",[[41.10500,29.02200],[41.07500,29.02500],[41.04500,29.03400],[41.00500,29.03500],[40.98620,29.02750]]),
  ("stay","ev","17:05","24:10"),
], [
  dict(kind="voice", at="12:30", dur=40.0, text="Okulda sınav haftası başladı. Öğleden sonraki ders için slaytları sayfa sayfa okumam lazım, özetler yetmiyor."),
], dict(ozet="Okulda uzun gün; sınav haftası başladı.", kisiler=[], etiketler=["okul"]))

def summary(d):
    voice = sum(1 for e in d["entries"] if e["kind"]=="voice")
    first = next((e.get("transcript") or e.get("text") for e in d["entries"] if (e.get("transcript") or e.get("text"))), None)
    if first and len(first) > 90: first = first[:90].rsplit(" ",1)[0] + "…"
    return dict(day=d["day"], entry_count=len(d["entries"]), voice_count=voice, first_line=first, places=d["fields"]["yerler"])

D0e = {e["id"]: e for e in D0["entries"]}
ids = list(D0e)
ask = [
  dict(match=["nerede","nere","yer"], question="Bugün nerelerdeydim?", answer="Güne Kadıköy'deki evde başladın. 08:12'de iskeleye yürüdün, 08:45 vapuruyla Beşiktaş'a geçtin ve Köşe Kahve'de bir saatten fazla oturdun; Defter fikrini orada kaydettin. 10:46'dan 18:32'ye kadar ofisteydin. Dönüşte Moda Sahili'nde 40 dakika kaldın, 20:19'dan beri evdesin.",
       sources=[dict(kind="day", ref="{D0}", title="Bugünün günlüğü"), dict(kind="entry", ref=ids[1], title="Kafede, 09:41"), dict(kind="entry", ref=ids[3], title="Moda Sahili, 19:38")]),
  dict(match=["ali"], question="Ali'yle en son ne konuştuk?", answer="Bugün öğle yemeğinde Ali'yle buluştun ve Defter'in konum kısmını anlattın. Notuna göre en çok \"burada değildim\" düzeltmesini sevdi.",
       sources=[dict(kind="entry", ref=ids[2], title="Yazılı not, 13:05")]),
  dict(match=["koş","spor"], question="Bu hafta koşuya çıktım mı?", answer="Dün sabah 07:40'ta Fenerbahçe Parkı'na kadar koştun, 45 dakika sürdü. Kaydında haftada üç gün hedefini tuttuğunu söylüyorsun. Bugün koşu yok; akşam yarın sabah çıkmak istediğini söyledin.",
       sources=[dict(kind="day", ref="{D-1}", title="Dünün günlüğü"), dict(kind="entry", ref=ids[3], title="Moda Sahili, 19:38")]),
]
out = dict(
  _note="Defter demo verisi. API.md v1 biçimi; {D0} bugünün, {D-1} dünün gün anahtarıdır, uygulama yüklerken gerçek tarihe çevirir. app/tools/gen_demo.py ile üretildi.",
  days={"{D0}": D0, "{D-1}": D1, "{D-2}": D2},
  days_list=dict(days=[summary(D0), summary(D1), summary(D2)]),
  places=dict(places=[place(k) for k in PLACES]),
  ask=ask,
  ask_fallback=dict(answer="Demo kipteyim, yalnız örnek günü biliyorum. Gerçek cevaplar sunucudaki İkarus'tan gelir; Ayarlar'dan sunucu adresini girince bağlanırım.", sources=[dict(kind="day", ref="{D0}", title="Bugünün günlüğü")], engine="demo"),
)
json.dump(out, open(sys.argv[1], "w"), ensure_ascii=False, indent=1)
print("ok", len(D0["timeline"]), len(D0["entries"]), len(D0["grid"]))
