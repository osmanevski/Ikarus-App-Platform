# Defter API — sözleşme v1 (DONDURULDU, 19 Kas 2026)

> Sunucu (`server/`) ve uygulama (`app/`) bu dosyaya göre yazılır. Değişiklik
> yalnız bu dosyada, iki taraf birlikte güncellenerek yapılır. Tasarımın gerekçesi:
> vault'ta `🏰 300-Projects/Defter/README.md`.

## Genel

- Taban: `{BASE}/v1`. Geliştirmede `http://127.0.0.1:8787`.
- Kimlik: tek kullanıcı. Her istekte `Authorization: Bearer <DEFTER_TOKEN>`. Yoksa `401`.
- Gövde JSON, UTF-8. Zaman damgaları ISO 8601, saat dilimli (`2026-11-19T14:05:00+03:00`). Sunucu içeride UTC saklar, cevapta `Europe/Istanbul` ile döner.
- Kimlikler istemcide üretilen UUID (küçük harf). Aynı kimlikle tekrar gönderim **idempotent**: ikinci kez kayıt açmaz, mevcut kaydı döner. Çevrimdışı kuyruk buna dayanır.
- Hata: `{"error": {"code": "snake_case", "message": "Türkçe açıklama"}}`.

## Gün sınırı — Osman'ın günü 05:00'te biter

`00:00–04:59` arasındaki her şey **bir önceki güne** aittir. Saat damgası gerçek
saati korur. Gün anahtarı `YYYY-MM-DD`. Hem sunucu hem uygulama aynı kuralı uygular
(`day_of(ts) = (ts_istanbul - 5h).date()`).

## Uçlar

### `GET /v1/health`
Kimlik istemez. `{"ok": true, "version": "0.1.0", "engine": "stub|hermes|claude"}`

### `POST /v1/locations`
Konum noktaları, toplu.
```json
{"points": [
  {"id": "uuid", "ts": "…", "lat": 41.0, "lon": 29.0, "acc": 35.0,
   "source": "visit_arrival|visit_departure|significant|record|manual",
   "speed": null}
]}
```
→ `200 {"accepted": 3, "duplicates": 0}`. `acc` metre. `acc > 1000` olan nokta kabul edilir ama durak tespitinde kullanılmaz.

### `POST /v1/activities`
iPhone hareket işlemcisinin (CoreMotion) geçmişi, toplu.
```json
{"segments": [
  {"start": "…", "end": "…",
   "type": "stationary|walking|running|cycling|automotive|unknown",
   "confidence": "low|medium|high"}
]}
```
→ `200 {"accepted": n}`. Aynı `start`+`type` tekrar gelirse üzerine yazılır.

### `POST /v1/entries`
Kayıt (sesli ya da yazılı). `multipart/form-data`:
- `meta` (JSON, zorunlu):
  ```json
  {"id": "uuid", "created_at": "…", "kind": "voice|text",
   "text": null, "lat": 41.0, "lon": 29.0, "acc": 12.0, "duration_s": 42.5}
  ```
- `audio` (dosya, `kind=voice` ise zorunlu): `audio/m4a` (AAC). En çok 200 MB.

→ `202` + Entry. Ses kaydı sırayla: `queued → transcribing → done | failed`.

### `GET /v1/entries/{id}` → Entry
```json
{"id": "uuid", "day": "2026-11-19", "created_at": "…", "kind": "voice",
 "text": null,
 "transcript": "…", "transcript_kind": "whisper",
 "status": "queued|transcribing|done|failed", "error": null,
 "duration_s": 42.5,
 "audio": {"state": "pending|local|uploaded|missing", "drive_id": null},
 "location": {"lat": 41.0, "lon": 29.0, "acc": 12.0},
 "stay_id": "uuid|null"}
```
`audio.state = uploaded` olduğunda asıl ses **yalnız Drive'dadır**; istemci kendi
kopyasını ancak bu durumu gördükten sonra siler.

### `GET /v1/entries/{id}/audio`
Asıl sesi verir (Drive'dan akış ya da yönlendirme). Yoksa `404`.

### `PATCH /v1/entries/{id}`
`{"text": "…"}` yalnız `kind=text` için. Döküm düzeltmesi: `{"transcript": "…"}`
→ `transcript_kind` `whisper+duzeltildi` olur.

### `GET /v1/days/{day}` → Day
```json
{"day": "2026-11-19",
 "entries": [Entry, …],
 "timeline": [
   {"type": "stay", "id": "uuid", "start": "…", "end": "…",
    "place": {"id": "uuid", "name": "Ev", "named_by": "osman|map|google|null",
              "lat": 41.0, "lon": 29.0},
    "entry_ids": ["uuid"]},
   {"type": "move", "id": "uuid", "start": "…", "end": "…",
    "mode": "walking|running|cycling|automotive|unknown",
    "distance_m": 3200, "path": [[41.0, 29.0], [41.01, 29.02]],
    "entry_ids": []}
 ],
 "grid": [{"slot": "2026-11-19T05:00:00+03:00", "place_id": "uuid|null",
           "label": "Ev", "moving": false}],
 "fields": {"ozet": null, "kisiler": [], "yerler": ["Ev", "Moda Sahili"],
            "etiketler": []}}
```
- `grid`: 05:00'ten ertesi 05:00'e 48 adet 30 dakikalık dilim. Hareketsizken son
  durak devam eder; veri olmayan dilim `place_id: null, label: null`.
- `timeline` ve `grid` sunucuda **türetilir**; ham noktalardan her istekte yeniden
  hesaplanabilir olmalı (önbellek serbest, gerçek kaynak ham noktalar).
- `fields.yerler` duraklardan türer; diğer alanları AI doldurur (v1'de boş olabilir).

### `GET /v1/days?from=YYYY-MM-DD&to=YYYY-MM-DD`
`{"days": [{"day": "…", "entry_count": 3, "voice_count": 2, "first_line": "…",
"places": ["Ev"]}]}`, yeniden eskiye.

### `GET /v1/places` · `PATCH /v1/places/{id}`
`PATCH {"name": "Ofis"}` → `named_by: "osman"`. `{"name": "…", "named_by": "map"}`: uygulamanın Apple Haritalar adı, yalnız adsız yere yazılır. Adlandırılmış yer kalıcıdır; yeni
bir durak bir yere **120 m** içindeyse o yere bağlanır.

### `PATCH /v1/timeline/stays/{id}`
Yanlış durağı düzeltme: `{"place_id": "uuid"}` ya da `{"name": "Yandaki kafe"}`
(yeni yer açar). Düzeltme kalıcıdır; yeniden türetmede korunur.

### `POST /v1/ask`
"İkarus'a sor".
```json
{"question": "Bugün nerelerdeydim?", "day": "2026-11-19"}
```
→ `200 {"answer": "…", "sources": [{"kind": "entry|day|note", "ref": "…", "title": "…"}],
"engine": "stub"}`. Motor sunucu ayarıdır (`DEFTER_ENGINE`), istemci seçmez.

## Durak tespiti (sunucu kuralı)

- Durak: en az **10 dakika** boyunca **150 m** yarıçapında kalan noktalar; ya da
  bir `visit_arrival`–`visit_departure` çifti (öncelikli).
- Hareket: iki durak arası. `mode`, o aralıkla en çok örtüşen CoreMotion
  segmentinden; yoksa hızdan (>25 km/s automotive, >8 cycling, >2 walking).
- Kayıt, oluşturulduğu anı kapsayan durağa ya da harekete bağlanır (`entry_ids`).

## Mahremiyet

Konum, ses ve döküm yalnız bu sunucuda ve Osman'ın Drive'ında. Dış modele (Jev,
Gemini, mem0) gönderilmez. `ask` motoru sunucudaki CLI'dır.

---

# v1.1 — Notlarım (DONDURULDU, 19 Kas 2026)

Notion Ana Sayfa'nın karşılığı. Sunucu vault'un **salt-okunur** kopyasını okur
(`DEFTER_VAULT`, sunucuda `/var/lib/defter/vault`; `🔐 400-Vault` bu kopyada yoktur).
Hiçbir uç vault'a yazmaz.

## Kaynaklar

| Anahtar | Etiket | Simge (SF Symbol) | Kaynak dosya (`🧠 500-Knowledge/Notion-Aynası/`) | Tür |
|---|---|---|---|---|
| `kisisel` | Kişisel | `person.text.rectangle` | `Kisisel.md` | pages |
| `kitaplar` | Kitaplar | `books.vertical` | `Kitaplar.md` | table |
| `filmler` | Filmler | `film` | `Filmler.md` | table |
| `siirler` | Şiir Defteri | `text.quote` | `Siirler.md` | table (+gövde varsa) |
| `ders` | Ders Notları | `graduationcap` | `Ders-Notlari.md` (+ vault ders notları, aşağıda) | pages |
| `arastirmalar` | Araştırmalar | `magnifyingglass` | `Arastirmalar.md` | pages |
| `yer-imleri` | Yer imleri | `bookmark` | `Yer-Imleri.md` | pages (yalnız giriş gövdesi olabilir) |
| `arsiv` | Arşiv | `archivebox` | `Arsiv.md` | pages |

- **table** dosyaları: frontmatter + Markdown tablo; ilk sütun başlık. Hücrelerde `\|` kaçışlı olabilir.
- **pages** dosyaları: her kayıt `<!-- notion-record -->` satırıyla başlar, ardından `## Başlık`,
  isteğe bağlı `*Konum: A › B*` satırı ve gövde. İlk işaretten önceki `# Başlık` altı metin = `intro`.
- **Ders Notları (vault):** `🏰 300-Projects/Okul-EEM/Ders-Notlari.md` varsa koleksiyon oradan kurulur.
  Hub'ın `# Başlık` altı = `intro`; her `## Ders` bölümü bir ders sayfası (`parent_path: [<donem>]`,
  frontmatter `donem`). `Okul-EEM/` altında frontmatter'ında `ders: <Ders>` olan her `.md` o dersin
  notu (`parent_path: [<Ders>]`, ders sayfasının hemen ardından); `sensitivity: sensitive` olanlar ve
  sembolik bağlar atlanır. Ders sayfasının sonuna "Bu dersin notları" listesi eklenir. Wikilink ve
  Mac'e özgü yerel bağlantılar düz metne iner. Notion aynasındaki notlar sona,
  `parent_path: ["Eski notlar (Notion)", …]` ile eklenir; ref'leri değişmez. Hub yoksa yalnız ayna.
- Dosya yoksa koleksiyon `count: 0` ile döner, hata vermez (dışa aktarım henüz yayımlanmamış olabilir).
- `Ana-Sayfa.md` (aynı klasör): frontmatter'da `devam_et: [{title, url}]`. Yoksa `continue: []`.
- Günlükler: `📓 700-Gunluk/<YYYY>/<YYYY-MM-DD>.md` (Notion) ve
  `📓 700-Gunluk/mesajlardan/<YYYY>/<YYYY-MM-DD>.md` (geriye dönük). Frontmatter: `date, ozet,
  kisiler, yerler, etiketler, durum, source`. Gövde `# tarih` başlığından sonrası. Gövde
  `<blank-page>` içeriyorsa ya da `<sqlite-table>` ile başlayan Notion şema dökümü taşıyorsa o kısım
  **boş sayılır** (Notion boş sayfası).

## `ref`

Not kimliği: `<koleksiyon>:<sha1(başlık + konum yolu)[:12]>`; tablo satırı için de aynı.
Günlük için `gun:<YYYY-MM-DD>`. Kararlı olmalı (aynı içerik → aynı ref).

## Uçlar

### `GET /v1/home`
```json
{"today": {"day": "2026-11-19", "entry_count": 2, "first_line": "…", "has_journal": true},
 "continue": [{"title": "Belki Bir Gün Uçarız", "collection": "kitaplar", "ref": "kitaplar:…|null"}],
 "collections": [{"key": "kisisel", "label": "Kişisel", "icon": "person.text.rectangle", "count": 5}, …6 kart],
 "links": [{"key": "yer-imleri", "label": "Yer imleri", "icon": "bookmark", "count": 0}],
 "archive": [{"key": "arsiv", "label": "Arşiv", "icon": "archivebox", "count": 9},
             {"key": "gunluk", "label": "Günlükler", "icon": "calendar", "count": 1321}],
 "mirror_exported": "2026-11-18T07:25:54+00:00"}
```
`collections` sırası sabit: kisisel, kitaplar, filmler, siirler, ders, arastirmalar.
`continue[].ref`: aynı başlıklı kayıt koleksiyonlarda bulunursa onun ref'i, yoksa null.

### `GET /v1/collections/{key}?q=&status=`
```json
{"key": "kitaplar", "label": "Kitaplar", "kind": "table",
 "columns": ["Kitaplar", "Yazar", "Tür", "Durum", "Dil", "Sayfa Sayısı", "Tarihler"],
 "facets": {"Durum": ["Okunuyor", "Planlandı", …]},
 "intro": null,
 "items": [{"ref": "kitaplar:…", "title": "Ulysses",
            "fields": {"Yazar": "James Joyce", "Durum": "Planlandı"},
            "subtitle": "James Joyce · Planlandı", "snippet": null, "has_body": false}]}
```
- `subtitle`: table için başlık dışındaki ilk iki dolu alan (`·` ile); pages için `Konum` ya da gövdenin ilk 80 karakteri.
- `facets`: table'da `Durum` sütunu varsa onun değerleri (sıklık sırasıyla). `status` parametresi bu sütuna süzer.
- `q`: başlık ve alanlarda, Türkçe büyük/küçük harf duyarsız (İ/ı, I/i doğru eşleşmeli).

### `GET /v1/notes/{ref}`
```json
{"ref": "…", "collection": "ders", "title": "…", "parent_path": ["…"],
 "fields": {}, "body_md": "…", "source": "notion-aynasi"}
```
`body_md` Markdown'dır; Notion'un kalan HTML etiketleri (`<b>`, `<code>`, `<br>`, `<mention …>Ad</mention>`,
`<page url=…>Ad</page>`) sunucuda Markdown'a ya da düz metne çevrilir. Bilinmeyen etiket atılır, metni kalır.

### `GET /v1/journal?from=&to=&q=`
Geçmiş günlük listesi (yeniden eskiye, varsayılan son 60 gün; `q` varsa tüm yıllarda arar, en çok 100):
`{"days": [{"day": "2026-11-16", "ozet": "…", "kisiler": [], "yerler": [], "etiketler": [], "sources": ["mesajlar"], "entry_count": 0}]}`.
Defter kayıtları (entries) olan günler de listede yer alır (`sources` içinde `"defter"`).

### `GET /v1/days/{day}` (genişletme)
Mevcut cevaba alan eklenir: `"journal": [{"source": "notion|mesajlar", "body_md": "…",
"ozet": "…", "kisiler": [], "yerler": [], "etiketler": []}]` (yoksa `[]`). `fields` boşsa journal'daki
alanlarla doldurulur.

### `GET /v1/search?q=`
`{"results": [{"kind": "note|day|entry", "ref": "…", "title": "…", "snippet": "…", "collection": "kitaplar|null", "day": "…|null"}]}`
En çok 50 sonuç; notlar, günlük gövdeleri ve Defter kayıt dökümleri birlikte. Snippet eşleşmenin çevresinden ~120 karakter.

---

# v1.2 — Bağlamlı "Sor" (DONDURULDU, 19 Kas 2026)

Notion'un sayfa içi AI çubuğunun karşılığı (Osman'ın ekran görüntüsü: açık sayfa
bağlam çipi olarak gelir, "Ask AI" alanı, model seçici, mikrofon). Her ekranda aynı
çubuk; açık olan şey otomatik bağlam olur, çipten kaldırılabilir.

### `GET /v1/ask/models`
`{"models": [{"id": "opus", "label": "Opus 5.5"}, {"id": "sonnet", "label": "Sonnet 5.5"},
{"id": "haiku", "label": "Haiku 5.5"}], "default": "opus"}`. Motor `stub` ise
`[{"id": "stub", "label": "Deneme"}]`.

### `POST /v1/ask` (genişletme, eski gövde geçerli kalır)
```json
{"question": "Bu kitabı ne zaman okumaya başlamıştım?",
 "day": "2026-11-19",
 "context": [{"kind": "note", "ref": "kitaplar:83e921bcafe4"},
             {"kind": "collection", "key": "kitaplar"},
             {"kind": "day", "day": "2026-11-18"},
             {"kind": "home"}],
 "model": "opus",
 "history": [{"role": "user", "text": "…"}, {"role": "assistant", "text": "…"}]}
```
- `context` verilmezse eski davranış: `day` (yoksa bugün) bağlamı.
- `context` boş liste `[]` ise sabit bağlam yok; yalnız arama bağlamı.
- Sunucu her soruda ayrıca soru sözcükleriyle `search` yapar ve en çok 8 sonucu
  bağlama ekler (vault geneli: notlar, günlükler, kayıtlar). 400-Vault yok.
- `history` en çok son 6 mesaj; sohbet sürekliliği için.
- Cevap: `{"answer": "…", "sources": [{"kind": "note|day|entry|collection", "ref": "…", "title": "…",
  "collection": "…|null", "day": "…|null"}], "engine": "claude", "model": "opus"}`.
  Kaynaklar yalnız bağlama gerçekten girmiş öğelerdir; istemci dokununca ilgili ekrana gider.
- Motor süresi en çok 120 sn; istemci bu sürede "düşünüyor" durumu gösterir, iptal edilebilir.

## v1.4 — Koleksiyon kayıtları (asıl kaynak vault dosyaları)

Osman, 19 Kas 2026: Filmler, Kitaplar, Şiirler'in asıl kaynağı vault'taki kayıt
dosyalarıdır: `🧠 500-Knowledge/Koleksiyonlar/{Filmler,Kitaplar,Şiirler}/<başlık>.md`,
kayıt başına bir dosya. Frontmatter'da sabit `id` (ref bundan türer:
`<key>:sha1(id)[:12]`, ad değişse de kalır), `type`, şema alanları; gövde not/şiir
metni. Obsidian'dan elle düzenlemek serbesttir. Klasör yoksa koleksiyon Notion
aynasından okunur ve düzenlenemez (`editable: false`, yazma uçları `409`).

### `GET /v1/collections/{key}` (genişletme)
`"editable": true` ve `"schema": [{"key": "puan", "label": "Puanım (10)", "type": "number",
"options": [], "column": true}, …]`. `type`: `text | number | select | multi | date`.
Seçim alanlarında `options` sabit seçenekler + kayıtlarda görülen değerler (sıklık sırasıyla).
`columns` aynanın sütun etiketleriyle aynıdır (uygulama değişmeden okur).

### `GET /v1/notes/{ref}` (genişletme)
Koleksiyon kaydında `"data": {"yil": 1957, "tur": ["Dram"], …}` (şema anahtarıyla ham
değerler), `"editable": true`, `"source": "koleksiyon"`.

### `POST /v1/collections/{key}/items`
`{"title": "…", "data": {…}, "body_md": "…"}` → Note. `title` zorunlu.
### `PATCH /v1/collections/{key}/items/{ref}`
Yalnız verilen alanlar değişir; `data` içinde `null` alanı boşaltır. Bilinmeyen alan,
hatalı sayı/tarih → `422 invalid_field`.
### `DELETE /v1/collections/{key}/items/{ref}` · `POST …/{ref}/restore`
Silme dosyayı vault'tan kaldırır (git geçmişinde kalır); `restore` son silinen hâli geri yazar.

Yazma akışı: düzenleme Defter'in `collection_edits` kuyruğuna girer ve okumaya hemen
bindirilir. `defter-koleksiyon-yayin` (root, dakikada bir) bekleyenleri publisher deposunun
sparse worktree'sinde dosyalara uygular (yalnız değişen alanlar; dosyanın geri kalanı ve
elle eklenmiş alanlar korunur), "Defter" kimliğiyle commit + push eder, satırları işaretler,
Defter'in vault kopyasını tazeler. Beyaz liste yalnız `Koleksiyonlar/`; bir turda 25'ten
çok silme durdurur.

## v1.5 — Ders PDF'leri (salt-okunur, vault dışında)

Osman, 20 Kas 2026: telefon için hazırlanmış ders PDF'leri (`$DERS_PDF_KAYNAK/<Ders>/*-Telefon.pdf`)
uygulamada ders sayfasının altında açılır. PDF'ler **vault'a ve GitHub'a girmez**; yalnız Defter
sunucusunda durur: `DEFTER_DERS_PDF` (canlıda `/var/lib/defter/ders-pdf`), düzen `<Ders>/<dosya>.pdf`.
Mac'ten tek yön `server/scripts/ders-pdf-esitle` gönderir (yalnız `*-Telefon.pdf`, yansı: Mac'te
silinen sunucuda da silinir; sahip `defter:defter`).

- Eşleme: klasör adı, Ders Notları hub'ının `## Ders` başlığıyla NFC + Türkçe harf duyarsız
  karşılaştırılır (macOS'tan NFD gelen ad da eşleşir). Hub'da bölümü olmayan klasör görünmez.
- Yalnız ders klasörünün doğrudan altındaki `.pdf` dosyaları; gizli girdi, sembolik bağ, alt klasör ve
  kökteki dosyalar atlanır.
- `id`: `sha1(<katlanmış ders adı> + "/" + <NFC dosya adı>)[:16]`, 16 küçük onaltılık. İçerik değişse
  de aynı kalır; istemci önbelleği `size` + `modified` ile tazelenir. Dosya yolu istemciden alınmaz.
- `title`: dosya adından `-Telefon.pdf` atılır, `-`/`_` boşluk olur.

### `GET /v1/notes/{ref}` (genişletme)
Ders sayfasında (hub bölümü) `"pdfs": [{"id": "3f2a…", "title": "Kontrol Ezber Notu",
"file": "Kontrol-Ezber-Notu-Telefon.pdf", "size": 412345, "modified": "2026-11-07T06:15:00+00:00"}]`
(dosya yoksa `[]`). Ders sayfası olmayan notta alan yoktur. Sıra: başlığa göre.

### `GET /v1/collections/ders` (genişletme)
Ders sayfası satırlarında `"pdf_count": 2`. Diğer satırlarda alan yoktur.

### `GET /v1/ders-pdf/{id}`
PDF'in kendisi: `200 application/pdf`, `Content-Disposition: inline; filename*=UTF-8''…`, `ETag`
ve `Last-Modified` ile. Bilinmeyen ya da biçimsiz kimlik → `404 pdf_not_found`. Kimlik ister.

### Google zaman çizelgesi içe aktarımı (sunucuda, tek seferlik)
`python -m defter.google_timeline --db … --file Timeline.json [--dry] [--until ISO]`. Telefondan dışa
aktarılan Google Haritalar zaman çizelgesi ham veri olarak girer: durak → `visit_arrival`/`visit_departure`,
rota → `google` kaynaklı nokta, yolculuk → hareket kaydı (3 saatten uzun ve <2 km/s ise veri boşluğu,
`unknown`). Kimlikler `g-…`, yeniden çalıştırmak çoğaltmaz. Varsayılan sınır Defter'in ilk kendi noktası.
Google'ın Ev/İş yerleri `named_by: "google"` ile adlanır; 150 m içinde var olan yer ezilmez.

## v1.6 — Notlar görünümü: Notion simgeleri, renkleri ve kapakları

Osman, 20 Kas 2026: "Notion'da renkli emojiler, görseller vardı; notlar kısmında tek düze renkler
ve yazılar var." Bütün alanlar eklemedir; eski istemci yok sayar. `title` değişmez (ref, arama ve
PDF eşlemesi aynı kalır); simge ayrı alandadır.

- `emoji` (metin | null): sayfanın Notion simgesi. Aynada Notion simgeyi başlığın önüne yazar
  (`"🗺️ Moda 1951"`): baştaki simge + boşluk + ad varsa ayrılır. Koleksiyonda aynanın frontmatter
  başlığı (`📓 Kişisel`), yoksa Notion'daki sayfa simgesi (sabit tablo `COLLECTION_STYLE`). Ders
  sayfasında hub frontmatter'ındaki `ikonlar:` blok listesi (`- Kontrol Sistemleri: 🎛️`); başlığa
  yazılmaz ki ref, PDF klasörü ve `ders:` eşlemesi değişmesin.
- `color` (koleksiyonda; `gray | brown | orange | yellow | green | blue | purple | pink | red` | null):
  Notion Ana Sayfa'daki kutucuğun callout rengi. İstemci kendi açık/koyu tonuna çevirir.
- `cover` (16 onaltılık kimlik | null): Notion kapak görseli. Görseller **vault'a ve GitHub'a girmez**;
  `DEFTER_KAPAK` (canlıda `/var/lib/defter/kapak`) klasöründe `kapaklar.json` + görseller durur, Mac'ten
  `server/scripts/kapak-esitle` gönderir. Manifest anahtarları: `home`, koleksiyon anahtarı ya da
  `<koleksiyon>/<sayfa başlığı>` (Türkçe katlanarak, simgesiz de eşlenir). Kimlik
  `sha1(dosya adı + boyut + mtime)[:16]`: dosya değişince kimlik değişir. Kök dışı, gizli, sembolik
  bağ, 8 MB'tan büyük ya da `jpg/jpeg/png/webp` dışı dosya atlanır.

| Uç | Eklenen alanlar |
|---|---|
| `GET /v1/home` | `cover` (ana sayfa); her kartta `emoji`, `color`, `cover`; `continue[]` öğesinde `emoji` |
| `GET /v1/collections/{key}` | `emoji`, `color`, `cover`; her `items[]` öğesinde `emoji` |
| `GET /v1/notes/{ref}` | `emoji`, `cover` |
| `GET /v1/search` | not sonucunda `emoji` |

### `GET /v1/kapak/{id}`
Görselin kendisi (`image/jpeg | image/png | image/webp`), `Cache-Control: private, max-age=31536000,
immutable`. Bilinmeyen ya da biçimsiz kimlik → `404 cover_not_found`. Kimlik ister.

## v1.7 — Kayıtlardan eser önerisi ("Filmlere ekleyeyim mi?")

Osman, 20 Kas 2026: sesli/yazılı kayıt yalnız günlüğe gidiyordu; 19 Kas'taki "Dehet Bey izledim.
Kötüydü. … Hani dört." Filmler'e hiç ulaşmadı. Kayıt izlenen bir filmden söz ediyorsa uygulama
**sorar**; Osman "Ekle" demeden koleksiyona hiçbir şey yazılmaz.

Sunucu akışı (`defter/eser_oneri.py`, dakikada bir arka plan turu):
1. Aday: son 3 günün silinmemiş kayıtları; yazılı not ya da dökümü bitmiş ses, son değişiklikten
   2 dk geçmiş. Metin imzası (`sha1`) taranmış imzayla aynıysa atlanır.
2. Ön süzgeç (model yok): katlanmış metinde `izled… | izlemiş | seyrett… | film… | sinema…`
   geçmeyen kayıt modele gitmez.
3. Süzgeçten geçen kayıt başına tek `sonnet` çağrısı (tur başına en çok 5): Osman'ın izlediğini
   söylediği filmler, puan (10 üzerinden), not, alıntı. Döküm hatası düzeltilir ("Dehet Bey" →
   "Dehşet Bey"). Motor hatası en çok 3 kez yeniden denenir.
4. Her film `POST /v1/collections/capture`'ın yazma yolunun yazmayan planıyla değerlendirilir:
   yeni (`create`), var olanı günceller (`update`: durum/puan/not), aynı (`unchanged` → öneri
   açılmaz).
5. Öneri bekler. Aynı kayıtta aynı eser için ikinci öneri açılmaz (yoksayılan yoksayılı kalır,
   kayıt metni düzeltilse de); başka kayıttan aynı eser için bekleyen öneri varsa ikincisi açılmaz.

### `GET /v1/suggestions?status=pending|accepted|dismissed`
Varsayılan `pending`, en yeni önce, en çok 50. Bekleyen öneride plan her okumada yeniden kurulur
(Osman bu arada eklediyse kart güncellemeye döner ya da düşer).
```json
{"suggestions": [{"id": "…", "entry_id": "…", "day": "2026-11-19", "collection": "filmler",
  "collection_label": "Filmler", "title": "Dehşet Bey", "excerpt": "Dehet Bey izledim. Kötüydü.",
  "status": "pending", "created_at": "…", "resolved_at": null, "result": null,
  "action": "create", "fields": {"Durum": "İzlendi", "Puanım (10)": "4"},
  "summary": "İzlendi · Puan 4", "note": "Kötüydü.", "question": "Filmlere ekleyeyim mi?"}]}
```
`action: "update"` iken `question` "Filmlerdeki kaydı güncelleyeyim mi?", `fields` yalnız değişecek
alanlar, `ref` var olan kayıt.

### `POST /v1/suggestions/{id}/accept`
Önerinin tahminini koleksiyona yazar (capture ile aynı yol: `collection_edits` kuyruğu → yayın).
Döner: öneri, `status: "accepted"`, `result` = capture cevabı (`created | updated | unchanged`,
`message`). İkinci çağrı zararsızdır. Yoksayılmış öneride `409 suggestion_resolved`.

### `POST /v1/suggestions/{id}/dismiss`
`status: "dismissed"`, kalıcı. Eklenmiş öneride `409 suggestion_resolved`. Bilinmeyen kimlik → `404`.

### `POST /v1/suggestions/scan` `{"days": 7}`
Tek seferlik geriye dönük tarama (1–120 gün, varsayılan 7): aynı kurallar, tur sınırı yok, eşzamanlı.
Döner: `{"checked", "filtered", "asked", "suggested": [id…], "errors", "deferred"}`. Motor yoksa
`503 engine_unavailable`.

### `POST /v1/collections/capture` `{"text": "…"}` (Hermes, `defter-eser`)
Telegram eser mesajını sınıflandırıp hemen yazar (Osman'ın açık komutu olduğu için sormaz).
Döner: `{"action": "created|updated|unchanged|none|ask", "collection", "ref", "title", "fields", "message"}`.

## v1.8 — Fotoğraflar ve günlüğün özet sayıları

Fotoğraf güne ya da bir kayıt kartına eklenir. Saklama sunucu diskinde
(`<DEFTER_DATA>/foto/YYYY/MM/<id>.<uzantı>`, gece yedeğine girer); asıl ses Drive'da kalır.
İstemci uzun kenarı en çok 2560 px JPEG gönderir. Tür dosyanın başından okunur
(JPEG, PNG, HEIC, WebP); sınır 25 MB.

### `POST /v1/photos` (multipart: `meta` JSON + `photo` dosya)

`meta`: `{"id": "<uuid>", "day": "YYYY-MM-DD", "entry_id": "<kayıt>"?, "width"?, "height"?, "taken_at"?}`.
`entry_id` verilirse gün kartın günüdür. Aynı `id` ile tekrar gönderim mevcut kaydı döner (200);
yeni kayıt 201. Hatalar: 415 `unsupported_image`, 413 `photo_too_large`, 404 `entry_not_found`,
422 `invalid_id` / `invalid_meta`.

Cevap: `{"id", "day", "entry_id", "media_type", "bytes", "width", "height", "taken_at", "created_at"}`.

### `GET /v1/days/{day}` (genişletme)

`photos`: günün fotoğrafları (yukarıdaki biçim), çekilme ya da ekleme zamanına göre sıralı.
Eski istemci alanı yok sayar.

### `GET /v1/photos/{id}` · `DELETE /v1/photos/{id}` · `POST /v1/photos/{id}/restore`

Görselin baytları (`Cache-Control: immutable`); silme geri alınabilir (dosya diskte kalır).

### `GET /v1/insights`

`{"days_written", "days_this_year", "streak_current", "streak_longest", "words", "places",
"entries", "photos", "first_day", "today_written"}`. Seri: art arda yazılmış günler; bugün
henüz yazılmadıysa dünden geriye sayılır. `places`: bilinen yer sayısı.

## v1.9 — Yerler haritası

### `GET /v1/places/days`

Bütün günlerin tek haritası için: en az bir günde durağı olan her yer ve o yerde geçen günler.
`{"places": [{"id", "name", "named_by", "lat", "lon", "days": ["YYYY-MM-DD", …]}]}`; `days`
yeniden eskiye, yerler son görülme gününe göre. Kaynak durak önbelleğidir; konum verisi olup
önbellekte durağı olmayan gün bir kez türetilir (ilk çağrı yavaş olabilir). Bugün ve dün her
istekte yenilenir. `GET /v1/days`'in `places` alanından farkı: adla değil yer kimliğiyle bağlar
(aynı ad birden çok yerde geçebilir).
