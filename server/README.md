# Defter sunucusu (v1 + v1.1 Notlarım, yerel geliştirme)

Sözleşme: [`../docs/API.md`](../docs/API.md). Bu kod onu uygular; sözleşmeyi değiştirmez.

## Çalıştırma

```bash
cd server
uv sync                 # bağımlılıklar (.venv)
./run-dev.sh            # 127.0.0.1:8787, veri yoksa demo günü kurar
uv run pytest -q        # testler
```

> **`dev-token` yalnız geliştirme içindir.** `run-dev.sh` `DEFTER_TOKEN` verilmezse
> `dev-token` kullanır ve yalnız `127.0.0.1`'e bağlanır. Sunucuda bu betik kullanılmaz;
> gerçek token ortamdan verilir.

```bash
curl -s 127.0.0.1:8787/v1/health
curl -s -H 'Authorization: Bearer dev-token' 127.0.0.1:8787/v1/days/2026-11-12
```

## Demo gün

`scripts/demo_seed.py` sabit bir gün kurar: **12 Kasım 2026, perşembe**.
Ev (Moda) → yürüyüş → vapur → Beşiktaş'taki kafe → yürüyüş → Okul → araba (köprü) →
Moda Sahili → yürüyüş → Ev. 4 sesli kayıt (fake döküm, ses `afconvert` ile üretilmiş
kısa m4a), 1 yazılı not, CoreMotion segmentleri. Son sesli kayıt 13 Kasım 00:40'ta:
05:00 kuralıyla 12 Kasım'a düşer. Moda Sahili ziyaret çifti olmadan, yalnız noktalardan
kümelenir (iki tespit yolu da görünür).

```bash
uv run python scripts/demo_seed.py            # 2026-11-12
uv run python scripts/demo_seed.py --today    # aynı günü bugüne kaydırır
uv run python scripts/demo_seed.py --if-empty # kayıt varsa dokunmaz
rm -rf .data                                  # sıfırdan
```

Kimlikler deterministik; tekrar çalıştırmak çift kayıt açmaz.

## Ortam değişkenleri

| Değişken | Varsayılan | Not |
|---|---|---|
| `DEFTER_TOKEN` | — (zorunlu) | Bearer token. Yoksa sunucu açılmaz |
| `DEFTER_DATA` | `server/.data/` | SQLite (WAL), geçici sesler, yerel "Drive" |
| `DEFTER_TRANSCRIBER` | `fake` | `fake` · `mlx` · `faster` |
| `DEFTER_AUDIO_STORE` | `local:$DEFTER_DATA/drive/OsmanOS/Ses` | `local:<dizin>` · `rclone:<remote>:<yol>` |
| `DEFTER_ENGINE` | `stub` | `stub` · `claude` |
| `DEFTER_CLAUDE_BIN` | `claude` | `claude` motorunun ikili yolu |
| `DEFTER_MAX_AUDIO_MB` | `200` | Ses yükleme sınırı |
| `DEFTER_PORT` | `8787` | Yalnız `run-dev.sh` |
| `DEFTER_VAULT` | — | Vault'un salt-okunur kopyası (v1.1). Yoksa Notlarım uçları boş ama geçerli döner |

## Modüller

- `defter/timeline.py` — saf türetim: gün sınırı (05:00, Europe/Istanbul), durak tespiti
  (150 m / 10 dk, ziyaret çifti öncelikli), hareket modu (CoreMotion örtüşmesi, yoksa hız),
  48 × 30 dk grid, yer bağlama (120 m, Osman'ın adlandırdığı yer önce), düzeltmeler.
  HTTP ve veritabanı bilmez; aynı girdi aynı kimlikleri verir.
- `defter/service.py` — iş mantığı, arka plan ses işçisi (thread + kuyruk).
- `defter/app.py` — FastAPI uçları, hata biçimi, kimlik.
- `defter/db.py` — stdlib `sqlite3`, WAL. Zamanlar UTC saklanır, İstanbul saatiyle döner.

## v1.1 Notlarım (salt-okunur vault)

Uçlar: `GET /v1/home`, `/v1/collections/{key}?q=&status=`, `/v1/notes/{ref}`,
`/v1/journal?from=&to=&q=`, `/v1/search?q=`; `/v1/days/{day}` cevabına `journal` alanı.

```bash
DEFTER_VAULT=~/Projects/OsmanOS/Beyin ./run-dev.sh
curl -s -H 'Authorization: Bearer dev-token' 127.0.0.1:8787/v1/home
curl -s -H 'Authorization: Bearer dev-token' '127.0.0.1:8787/v1/collections/kitaplar?status=Okunuyor'
curl -s -H 'Authorization: Bearer dev-token' '127.0.0.1:8787/v1/journal?q=istanbul'
```

- `defter/vault.py` — ayrıştırıcı. Yalnız sabit yolları okur:
  `🧠 500-Knowledge/Notion-Aynası/{Kisisel,Kitaplar,Filmler,Siirler,Ders-Notlari,Arastirmalar,Yer-Imleri,Arsiv,Ana-Sayfa}.md`,
  `📓 700-Gunluk/<YYYY>/` + `📓 700-Gunluk/mesajlardan/<YYYY>/` altındaki `YYYY-MM-DD.md` ve
  Ders Notları için `🏰 300-Projects/Okul-EEM/` (hub `Ders-Notlari.md` + `ders:` frontmatter'lı notlar).
  Hiçbir yola yazmaz.
- `defter/notebook.py` — uçların mantığı; vault + Defter kayıtları (SQLite).
- `defter/ders_pdf.py` — ders PDF'leri (`DEFTER_DERS_PDF`, `<Ders>/<dosya>.pdf`, vault dışında).
  Ders sayfası `pdfs` listesini taşır, `GET /v1/ders-pdf/{id}` dosyayı verir; kimlik yol değildir.
  Mac'ten gönderim: `scripts/ders-pdf-esitle [-n]` (yalnız `*-Telefon.pdf`, tek yön, yansı).
- **Güvenlik:** `ref` dosya yolu değil, sunucunun kurduğu dizinde kimliktir
  (`<koleksiyon>:<sha1(başlık\nkonum)[:12]>`, aynı başlık tekrarında `\n#2` eklenir).
  Yollar `resolve()` sonrası kök içinde olmalı; adında `400-Vault` geçen hiçbir parça okunmaz,
  günlük klasöründe sembolik bağ atlanır.
- **Önbellek:** dosya başına `(mtime_ns, boyut)` anahtarlı bellek önbelleği; günlük listesi ve
  ref dizini de imzalarıyla tutulur. Vault kopyası yenilenince sonraki istek yeniden ayrıştırır.
  Açılışta arka planda ısınır.
- **Ayna biçimleri:** table dosyalarında `## Kayıt gövdeleri` altında `### <başlık>` + `*k: v · …*`;
  gövdenin kendi `###` başlıkları olabildiği için sınır, tablodaki sıradaki satırla eşleşen
  başlıktır. pages dosyalarında sınır `<!-- notion-record -->`.
- **Temizlik:** `<blank-page>`, `<iconMetadata>`, `<sqlite-table>` şema dökümü, soy satırları ve HTML
  yorumları atılır; geriye yalnız `---` kalırsa gövde boştur. Tamamen boş günlük (gövde, özet,
  alanlar boş) listelenmez ve sayılmaz. `<b> <i> <code> <br> <h1-6> <li>` Markdown'a,
  `<mention> <page>` düz metne; bilinmeyen etiket atılır, metni kalır. Çitli kod blokları dokunulmaz.
- **Arama:** Türkçe katlama `İ→i, I→ı`, sonra küçük harf (Python `lower()` İ'yi `i̇` yapar).
  Sorgu yalnız ASCII ise ikinci geçiş i/ı ayrımını gözetmez ("inception" → "Inception");
  Türkçe harfli sorgu ("ılık") yalnız kesin kuralla eşleşir.
- `/v1/search` sırası: başlık eşleşen notlar, Defter kayıtları, alan/gövde eşleşen notlar,
  günlükler (yeniden eskiye); en çok 50.

## Adaptörler

**Döküm** (`DEFTER_TRANSCRIBER`). Ağır bağımlılıklar opsiyonel extra; kurulu değilse
sunucu açılışta ne kurulacağını söyleyerek durur.
- `fake` — sabit metin; testler ve demo.
- `mlx` — Mac: `mlx-whisper`, `mlx-community/whisper-large-v3-turbo`, dil `tr`. `uv sync --extra mlx`.
- `faster` — sunucu: `faster-whisper` `small`, dil `tr`, CPU int8. `uv sync --extra faster`.

Sesli kayıt: `queued → transcribing → done | failed`. Döküm başarısız olsa da asıl ses
Drive'a gider. Yarım kalan işler sunucu açılışında yeniden kuyruğa girer.

**Asıl ses** (`DEFTER_AUDIO_STORE`). Yol: `<kök>/YYYY/MM/<id>.m4a`.
- `local:<dizin>` — Drive'ı taklit eder.
- `rclone:<remote>:<yol>` — örn. `rclone:gdrive:OsmanOS/Ses`. `rclone copyto`, sonra
  `rclone lsjson --files-only <klasör>` ile boyut karşılaştırması. Doğrulanınca
  `audio.state=uploaded`, `drive_id` = Drive dosya kimliği (lsjson `ID`), sunucudaki geçici
  kopya silinir. Doğrulanmazsa kopya kalır, `audio.state=local`. Testlerde rclone
  çalıştırılmaz, yalnız komut kurgusu doğrulanır.

**Motor** (`DEFTER_ENGINE`, `/v1/ask`). API anahtarı kullanan yol yok.
- `stub` — o günün durak ve kayıtlarından kaynaklı döküm; dış çağrı yok.
- `claude` — `claude -p --output-format text`; soru + günün bağlamı stdin'den, 120 sn
  sınır. Alt sürece `ANTHROPIC_API_KEY` geçirilmez (abonelikle çalışır).

## Sonraki adımlar

1. **Sunucuya kurulum:** systemd birimi, gerçek token, `faster` döküm, `rclone:` deposu
   (Drive yetkisi: `osmanos-drive-yedek`'in yetkisi yeniden kullanılabilir mi, bakılmadı),
   TLS'li ters vekil arkasında yayın.
2. **Vault'a günlük yazımı:** döküm ve yazılı kayıtların günün dosyasına Osman'ın sözü
   olarak eklenmesi, `Yerler` alanı ve `yerler.md` dizini; git push (Hermes yazıcısı gibi).
3. **Hermes motoru:** `/v1/ask` için sunucudaki İkarus (Hermes) geçidi; `engine: "hermes"`.
4. Alan doldurma (özet, kişiler, etiketler), Google Maps zaman çizelgesi içe aktarımı,
   hareketlerin CoreMotion segmentlerine bölünmesi (yürüyüş + vapur + yürüyüş).
