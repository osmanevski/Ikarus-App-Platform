# İkarus App Platform

Kişisel bir günlük ve asistan platformu: iPhone ve Mac uygulaması (**İkarus**) ile onun konuştuğu
kendi barındırdığın sunucu (**Defter**). Veri senin sunucunda durur; takvim, anımsatıcılar ve
fotoğraflar cihazdan çıkmaz.

*A self-hosted personal journal and assistant: SwiftUI apps for iOS and macOS plus a Python server.
The UI and docs are in Turkish.*

## Ne yapar

- **Gün:** konumdan çıkarılan duraklar ve yolculuklar, o günün sesli/yazılı notları, harcamalar ve
  fotoğraflar tek bir zaman çizelgesinde.
- **Sesli not:** uygulamadan, Siri'den, widget'tan ya da Denetim Merkezi'nden kayıt; döküm sunucuda
  çıkar (Whisper). Nottaki "yarın 10'da toplantı ekle" gibi açık komutlar cihazda takvime ya da
  anımsatıcılara yazılır; uygulama kapalıyken sessiz bildirimle uyanır.
- **İkarus'a sor:** günlüğün ve notların üzerinden soru-cevap.
- **Notlar ve koleksiyonlar:** kitaplar, filmler, araştırmalar, ders notları.
- **Mac:** gün, hafta ve ay görünümleri; takvim, fotoğraflar ve yerler haritası.
- **Gizlilik:** Face ID kilidi; token yalnız cihazın Anahtar Zinciri'nde.

## Yapı

```
app/      SwiftUI uygulaması (iOS, macOS, widget) — XcodeGen projesi
server/   FastAPI sunucusu (Python 3.11+), SQLite
docs/     API sözleşmesi (docs/API.md) ve bildirim sözleşmesi
```

## Sunucu

```bash
cd server
uv sync
./run-dev.sh        # 127.0.0.1:8787, demo günü kurar, token: dev-token
uv run pytest -q
```

Ayrıntı ve ortam değişkenleri: [`server/README.md`](server/README.md). Üretimde token ve diğer
ayarlar ortamdan verilir (`DEFTER_TOKEN`, `DEFTER_DATA`, `DEFTER_TRANSCRIBER` …); örnek systemd
birimi `server/deploy/defter.service`.

## Uygulama

```bash
cd app
xcodegen generate
open Defter.xcodeproj
```

Kendi ayarların `Config/Yerel.xcconfig` dosyasına (git'e girmez; `Config/Sunucu.xcconfig` onu okur):

```
DEFTER_SERVER = https:/$()/alan-adin/defter
DEVELOPMENT_TEAM = <Apple takım kimliğin>
```

Sunucu adresi boş kalırsa uygulama onu Ayarlar > Sunucu'dan ister. Demo verisiyle denemek için
uygulamayı `-demo` argümanıyla aç. Birim testleri Mac'te çalışır:

```bash
xcodebuild test -project Defter.xcodeproj -scheme DefterTests -destination 'platform=macOS'
```

Paket kimlikleri `com.osmanevski.defter*`; kendi hesabınla imzalamak için `project.yml` içindeki
`bundleIdPrefix` ve kimlikleri değiştir.

## Durum

Tek kişilik, kişisel kullanım için geliştirilen bir proje; kurulum belgeleri ve genel kullanıma
dönük ayarlar eksik olabilir.
