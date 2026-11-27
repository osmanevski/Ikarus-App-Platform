# İkarus (Defter) — tasarım kuralları (v4 · Sade ve Cam, 20 Kasım 2026)

> Yön: sakin, kişisel bir defter; Almıla ile aynı dil. Renkli bir zemin, üstünde yaprak
> kartlar, mürekkep düğmeler, tek vurgu. Apple'ın yerel dili: SF, SF Symbols, sistem
> çubukları (iOS 26'da Liquid Glass). Telefonda açıklama paragrafı yok (dipnotlar yalnız Mac'te).
>
> Tokenlar tek yerde: `Shared/UI/Theme.swift`. Yüzeyler tek yerde: `Shared/UI/Surfaces.swift`.
> Ekranlar renk, saydamlık ya da yüzey kararı vermez; yeni bir ihtiyaç önce bu tabloya girer.
> Okunurluk için sonradan bir ekrana panel ya da perde eklemek gerekiyorsa tablo yanlıştır.
>
> **Neden v4:** Kâğıt → Klasik → zemin tonu → Renkli çerçeve → Notion kutucukları üst üste
> eklenmişti (Osman: "üzerine ekleme biriktirmesi… çirkin duruyor"). v4 hepsinin yerine tek
> kural koyar. Kaldırılanlar: Kâğıt ve Klasik temaları, serif gövde, beş vurgu rengi, ayrı
> "Açık / koyu" ayarı, içerikte çizilen cam daire düğmeler, zeminde çıplak duran `surface`
> kutuları. Renkli (renk çerçeve + iç panel) bilerek alınmadı: telefonda içeriği daraltıyordu.
> Kaynak: Almıla `Design/Look.swift`, `Design/Surfaces.swift`, `docs/TEMA.md`.

## 0. Görünüm: üç seçim

Ayarlar → Görünüm. Seçim anında bütün uygulamaya yansır; Ayarlar sayfası açık kalır.

| Seçim | Değerler | Anahtar · argüman |
|---|---|---|
| Görünüm | **Sade** (varsayılan) · **Cam** | `ui.stil` · `-stil sade\|cam` |
| Renk | Kahve (varsayılan) · Siyah · Lacivert · Zeytin · Bordo · Antrasit | `ui.renk` · `-renk …` |
| Açık / koyu | Seçili renk dairesine **yeniden dokunuş**. Hiç dokunulmadıysa sistemi izler | `ui.ic` · `-ic acik\|koyu\|oto` |
| Arka plan | Yok (varsayılan) · Kız Kulesi · Boğaz · Süleymaniye · Göl · Dağ | `ui.arka` · `-arka yok\|kizkulesi\|…` |

Türetilen (`Look`):

```
foto    = arka ≠ yok
şema    = foto ? koyu : (ic seçilmişse ic, değilse sistem)        // pencere bu şemaya geçer
zemin   = şema koyu ? renk.koyu : renk.acik                        // Theme.ground
perde   = foto ? rgba(15,14,12, a) : yok;  a = max(.62, kenarda #C4BDB1 için 4.5:1 veren en düşük), en çok .90
```

| Renk | açık zemin | koyu zemin |
|---|---|---|
| Kahve | `#EADCCB` | `#351101` |
| Siyah | `#F2EDE4` | `#0F0E0C` |
| Lacivert | `#E3EAF0` | `#0F1A2B` |
| Zeytin | `#E3E8DC` | `#1B2214` |
| Bordo | `#F0E3DF` | `#2A0C10` |
| Antrasit | `#E4E4E0` | `#1E1F22` |

| Görünüm | Zemin | İçerik | Kart yüzeyi |
|---|---|---|---|
| Sade | renk tonu, düz (ya da fotoğraf + perde) | doğrudan zeminde | yaprak opak, 1 pt `rule`, hafif gölge |
| Cam | aynı | doğrudan zeminde | yaprak %90, beyaz kenar (%55 açık / %9 koyu) + üst parıltı, hafif gölge. Malzeme ve bulanıklık yok: cam yalnız sistem çubuklarında |

- Yeni renge dokunmak rengi seçer ve fotoğrafı kaldırır; açık/koyu olduğu gibi kalır.
- Fotoğrafın üstünde içerik hep koyudur; renk daireleri o sırada yalnız sayfa (sheet) tonunu belirler.
- Saydamlığı Azalt açıkken Cam kartı Sade kartına döner.
- Sayfalar (sheet) fotoğrafsızdır: düz zemin tonu, form satırları yaprak.
- Sistem çubukları (gezinme, sekme) içerik şemasını izler; seçili sekme ve tint `accent`.

## 0.1 Üç akış

Aynı veri ve servisler; yalnız açılış ekranı ve ilk sekme değişir (`ui.flow`, `-flow A|B|C`).

| Akış | Açılış | Kayıt |
|---|---|---|
| **A · Mikrofon önce** | Tam ekran kayıt yüzeyi; üstte "Şu an: <yer>", altta son 3 kayıt (kart) | Ortada 168 pt düğme |
| **B · Gün akışı önce** | Bugün: gün şeridi, günün devamı, günlük, akış | Altta "Konuş" + "Yaz" |
| **C · Defter sayfası** | Bugünün sayfası: kayıtlar tek kartta paragraf gibi, saat + yer kenar notu | Altta "Konuş" + "Yaz" |

Sekmeler: `[açılış, Notlar, Çizelge, Günlük, İkarus]`. Ayarlar sekme değil: Notlar'ın çubuğundaki
dişliden sayfa olarak açılır (Mac'te ⌘,).

## 1. Renk

Açık ve koyu değerler; iki platform aynı (`Color(light:dark:)`). Ölçüm: `python3 tools/kontrast.py`
→ `hata: 0` olmalı (6 renk × açık/koyu × Sade/Cam; zemin, kart, çukur).

| Token | Açık | Koyu | Ne için | En düşük oran |
|---|---|---|---|---|
| `ground` | renk.acik | renk.koyu | Ekran zemini | — |
| `sheet` | `#FBF9F5` | `#181613` | Kart ("yaprak"), form satırı | — |
| `sunk` | `#EAE4D9` | `#211E1A` | Kart **içindeki** küçük yüzey: çip, kod, simge karesi, hap seçicinin çukuru | — |
| `ink` · `ink2` | `#0F0E0C` · `#2B2824` | `#F2EDE4` · `#DCD5C9` | Birincil metin · çip metni | 13.0 · 10.9 |
| `inkSecondary` | `#66615A` | `#A39C90` | Saat, süre, alan etiketi, özet (YK: `#47433C` · `#CFC8BC`) | 4.56 |
| `inkFaint` | `#807970` | `#7D776D` | **Yalnız metin olmayan** öğe: düğüm, ok, boş dilim | 3.19 |
| `rule` | `#DDD5C8` | `#2C2924` | Kart çizgisi, satır ayracı, çizelge çizgisi | dekoratif |
| `accent` | `#8A5524` | `#E3AF77` | Dokunulabilir metin, seçili sekme, tint | 4.58 |
| `accentFill` + `onAccent` | `#C98A4B` + `#0F0E0C` | `#D9A066` + `#0F0E0C` | Bugün dairesi, şimdiki durak, yolculuk dilimi | 6.63 |
| `accentSoft` | `#F0E2CF` | `#2E2418` | Kaynak çipi, sorunun balonu, kurulum uyarısı | — |
| `record` + `onRecord` | `#A63D2A` + `#FBF9F5` | `#E2826B` + `#0F0E0C` | **Süren** kayıt, gecikmiş anımsatıcı | 5.86 |
| `today` + beyaz | `#E02F26` | `#FF453A` | **Bugün**: takvimlerde bugün dairesi ve rakamı, bugün başlığı, şimdiki saat hapı ve çizgisi | 3.39 (büyük yazı) |
| `onInk` | `#F2EDE4` | `#0F0E0C` | Mürekkep dolgunun üstü: birincil düğme, seçili hap, bildirim | 16.5 |
| `free` | `inkSecondary` (fotoğrafta `#C4BDB1`) | | Zeminde serbest ikincil metin: sayfa etiketi, boş durum, dipnot | 4.54 |

Kurallar:
- **İçerik zeminin ailesinden (K1, 21 Kas).** Tablodaki `sheet`…`onInk` değerleri sıcak aile
  (Kahve, Siyah, Bordo) içindir. Antrasit, Lacivert ve Zeytin'de aynı açıklık korunur; renk özü ve
  doygunluğu ailenin olur (`Aile`: Antrasit 222°/%6, Lacivert 213°/%16, Zeytin 88°/%12). Kızıl ve bugün
  aileden bağımsızdır. Sistem kendi nötr paletini kullanır.
- **Vurgu da aileden (21 Kas).** `accent`, `accentFill`, `accentSoft` renge göre: Kahve turuncu
  (tablodaki değerler), Lacivert mavi, Zeytin yeşil, Bordo gül, Antrasit çelik mavisi; Siyah tek renk
  (mürekkep tonu, dokunulabilir yazı yarı kalın; Osman 21 Kas: bakır istemiyor). Sistem: iOS'ta Apple
  mavisi, Mac'te Mac'in vurgu rengi (`Vurgu` tablosu, `kontrast.py` ile ölçülü).
- **Bugünün tek rengi (K2).** Bugünü gösteren her işaret `today`. Kızıl (`record`) yalnız kayıtta.
- **Yazı rengi üç tane (K3).** `ink`/`ink2`, `inkSecondary`, dokunulabilirse `accent`. Takvim rengi
  yalnız etkinlik bloğunda (Mac ve telefon takvimi: başlık ve zemin de takvim renginde, Osman 21 Kas).
- **Vurgu tektir ve eylemdir.** Vurgu rengi metin yalnız dokunulabilir öğede. Durum simge +
  kelimeyle söylenir; renk tek başına bilgi taşımaz.
- **Birincil düğme mürekkeptir** (Almıla). Kızıl yalnız kayıt *sürerken* ve gecikmede görünür.
- `inkSecondary` Almıla'nın grafitinden bir tık koyu (`#6B665E` → `#66615A`): en koyu açık zeminde
  (Kahve) 4.5:1 için.
- Takvim rengi (EventKit) listede yalnız etkinlik satırındaki 4 pt çubukta.
- Notion kutucuk rengi (`color`) yalnız sayfa simgesinin karesinde (§6); metin rengi olmaz.

## 2. Yazı

Her yer SF (tek aile); Dinamik Yazı ile ölçeklenir, sabit punto yok. Serif kalktı.

| Token | Tanım | Ne için |
|---|---|---|
| `pageTitle` | `.largeTitle` bold, harf aralığı −0.8 | Sayfa başlığı (`PageHeader`) |
| `dayTitle` | `.title2` bold | Günlük'te takvimin altındaki gün başlığı |
| `sectionTitle` | `.headline` | Bölüm başlığı (kartın üstünde) |
| `journal` | `.body`, satır aralığı +3 | Günlük metni, döküm, not gövdesi |
| `placeName` · `ui` | `.body` medium · `.body` | Durak adı · düğme, form, sohbet |
| `noteTitle` | `.callout` medium | Satır başlığı (not, koleksiyon satırı) |
| `tileTitle` | `.subheadline` medium | Kutucuk adı |
| `meta` | `.footnote`, `monospacedDigit` | Saat aralığı, süre, sayı |
| `caption` | `.caption` medium | Sayfa etiketi, alan etiketi, çip |
| `noteHeading` · `mdH1…3` | `.title` bold · `.title2`/`.title3`/`.headline` | Kayıt kartı başlığı · Markdown başlıkları |

## 3. Aralık ve ölçü

`xs 4 · s 8 · m 12 · l 16 · xl 24 · xxl 32`. Yan kenar `edge` 16 (Mac 24) · kart iç boşluğu
`cardPad` 14 · bölümler arası `sectionGap` 24 · kart yarıçapı `radius` 12 · küçük yüzey
`radiusSmall` 8 · çizelge oluğu `gutter` 28 · sayfa simgesi `iconSize` 32 · dokunma ≥ 44.

## 4. Bileşenler

| Bileşen | Kural |
|---|---|
| **Kayıt düğmesi** | Bas-konuş: basılı tut, bırakınca kaydedilir; 0,35 sn'den kısa dokunuş kaydı atar. Dinlenirken `ink` dolu + mikrofon (`onInk`); basılı ve kayıtta `record` + dalga, altında gerçek mikrofon seviyesi. VoiceOver'da çift dokunuş aç/kapa. Mac'te araç çubuğunda düğme + süre (⇧⌘R, aç/kapa). Kayıt sürerken ekran kilitlenmez; kilit, çıkış ya da ses kesintisi kaydı o ana kadarkiyle saklar. |
| **Alt çubuk (B, C)** | "Konuş" (birincil, yukarıdaki kural) + "Yaz" (ikincil: kart yüzeyi). Arkasında zemin tonuna yumuşak geçiş (`Theme.barFade`): içerik düğmelerin arkasında okunmaz. |
| **Zaman çizelgesi** | Kart içinde. Solda `gutter` genişliğinde `rule` çizgisi. Durak: dolu `ink` düğüm (şimdiki `accentFill`). Hareket: içi boş `inkFaint` düğüm + mod ikonu. |
| **Kayıt** | Saat (`meta`) + durum rozeti, altında döküm (`journal`). Sesli kayıtta "Asıl ses" (satır içi eylem). |
| **Durum rozeti** | `caption`, ikon + kelime, zeminsiz: Sırada · Dökülüyor · Hazır · Hata. |
| **Gün şeridi** | 48 dilim (05:00 → 05:00), ardışık aynı tür tek blok. Durak `ink` %70, 6 pt; hareket `accentFill`, 3 pt; veri yok `rule`, 2 pt. Kendi kartında. |
| **Çip** | Kart içinde: `sunk` hap + `ink2` (kişi, yer, tür); kaynak ve seçili değer `accentSoft` + `accent`. |
| **Süzgeç hapı** (`Pill`) | Zeminde: seçili `ink` dolu + `onInk`, değilse kart yüzeyi. |
| **Hap seçici** (`HapPicker`) | `sunk` kapsül, seçili hap `ink` (Sade · Cam). |
| **Takvim (ay)** | Kart içinde. Seçili gün dolu daire (bugünse `accentFill`, değilse `ink`); bugün `accent` rakam; kaydı olan gün altında nokta. Gelecek günler `inkFaint`, devre dışı. |
| **Hafta şeridi** | Çizelge'de, kendi kartında; yana kaydırınca hafta değişir. |
| **Sohbet** | Soru sağda `accentSoft` balonda; cevap solda kartta, kaynak çipleri altında. |
| **Form** | Sistem `Form`; zemin düz ton, satır `sheet`. |
| **Bildirim** | `ink` dolu + `onInk`; kurulum uyarısı `accentSoft` + `ink`. |

## 5. Platform

| | iOS (iPhone) | macOS |
|---|---|---|
| Gezinme | `TabView` | `NavigationSplitView`: kenar çubuğu + içerik |
| Kayıt | Alt çubuk / büyük düğme | Araç çubuğunda düğme + süre |
| Konum | Yazar | **Yazmaz**, yalnız okur |
| Başlık eylemleri | Sistem araç çubuğu | Pencere çubuğu; içerikte kalanlar `headerIcon()` (kart yüzeyinde daire) |

## 6. Notlar

| Öğe | Kural |
|---|---|
| **Üst sıra** | `Bugün` (günün günlüğü) + `Devam et`: etiketli kart (`Panel`). Telefonda üst üste; ≥560 pt yan yana. |
| **Sayfa simgesi** (`PageIcon`) | Notion simgesi (API v1.6 `emoji`) küçük karede; kare koleksiyonun Notion tonunda (`color` → `Theme.notionTint`). Simge yoksa `sunk` karede SF Symbol. Kutucukta, satırda, "Devam et"te aynı. |
| **Koleksiyon kutucuğu** | 3 sütun. Sayfa simgesi + ad (`tileTitle`) + sayı (`meta`). Kart. |
| **Yer imleri, arşiv** | Tek kartta satırlar (`CardRows`): simge · ad · sayı · ok. "Geçmiş ve arşiv" kapalı başlar. |
| **Arama** | İçerikte, kart yüzeyinde hap. Sonuç: Notlar · Günlük · Kayıtlar başlıklarıyla kartlar. |
| **Koleksiyon ekranı** | Sayfa başı (kapak · sayı → simge + ad) · süzgeç hapları · kayıtlar tek kartta (`List` + `CardRowBackground`). Tablo görünümü aynı kartta yatay kayar. |
| **Not sayfası** | Sayfa başı (kapak · konum yolu → simge + ad) · alanlar kartı · PDF'ler · gövde kartı. |
| **Kapak** (`CoverBanner`) | Koleksiyon ve not sayfasının başında kart ölçüsünde şerit (API v1.6 `cover`). Notlar ana ekranında yok (sekme köklerinde başlık aynı yükseklikte durur). Arka plan fotoğrafı varken hiç gösterilmez: bir ekranda tek görsel. |
| **Markdown gövde** | Her zaman kartın içinde. Alıntı sol `inkFaint` çizgi + eğik; tablo `Grid`; kod `sunk`. |

## 7. Sor çubuğu

Kompozitör yüzen katmandır, sistem camı (`glassEffect`) kullanır: bağlam çipleri (`sunk` hap) ·
"İkarus'a sor" · alt sıra `+`, model menüsü, mikrofon / gönder (`ink` daire). iOS'ta araç
çubuğundaki ✦ ile açılır; cevap sayfası `.medium/.large`. İkarus sekmesi aynı sohbet, bağlamsız.

## 8. Ekran iskeleti

Her ekran aynı dört şeyle kurulur:

1. **Zemin** — `.screenBackground()` (sayfada `.sheetBackground()`).
2. **Sayfa başı** — `PageHeader`: etiket satırı (`caption`, `free`) → büyük başlık. Etiket boşken de
   yer tutar; sekmeler arasında başlık zıplamaz. Sistem çubuğu satır içidir ve başlığı yinelemez
   (`.pageBar(title)`); çubukta yalnız eylemler durur: en çok iki simge, fazlası ⋯ menüde.
3. **Bölüm** — `SectionHeading` / `PageSection`: zeminde bölüm adı, sağında en çok bir satır içi
   eylem (`.buttonStyle(.inlineLink)`), altında kart.
4. **Kart** — `.card()` / `.cardPadded()`. Okunan her içerik karttadır; zeminde yalnız başlıklar,
   etiketler ve boş durum cümlesi durur. Kartın içinde ikinci kart olmaz; içerideki yüzey `sunk`tır.

| Sekme | Etiket satırı | Başlık |
|---|---|---|
| Bugün | tarih + gün | Bugün |
| Sayfa (C) | Bugün · gün | tarih |
| Notlar | not sayısı | Notlar |
| Çizelge | göreli gün · gün adı | tarih (dokununca takvim) |
| Günlük | — | Günlük |
| İkarus | model | İkarus |
| Koleksiyon · Not · Gün | kayıt sayısı · konum yolu · göreli gün | simge + ad · tarih |

Düğme dili, başka yok: **birincil** (`.block`: `ink` dolu) · **ikincil** (`.blockSecondary`: kart
yüzeyi) · **çubuk eylemi** (sistem araç çubuğu, yalnız simge) · **satır içi eylem** (`.inlineLink`:
`accent` metin, dokunma alanı 44).

Yüzen katman: sekme çubuğu dışında en çok bir grup (alt çubuk ya da Sor kompozitörü); içerik
`safeAreaInset` ile ona yer açar. Gölge yalnız kartın hafif gölgesi ve sistemin yüzen öğeleri.
Simge: yalnız SF Symbols; sekme çubuğunda dolu varyantı olanlar.

## 9. Bilinenler

1. Yalnız simülatörde bakıldı (iPhone 17, demo veri): `docs/ekranlar/sade-cam/`. Gerçek iPhone'da
   ve gerçek sunucu verisiyle (uzun listeler, gerçek kapaklar) bakılmadı.
2. Mac hedefi derlendi ve testler geçti; pencere görsel olarak açılmadı.
3. `docs/ekranlar/` altındaki eski görüntüler (`*-paper-*`, `*-system-*`, `klasik/`) kaldırılan
   temaları gösterir; karşılaştırma için duruyor.
4. Kendi fotoğrafını arka plan yapma (Almıla'daki PhotosPicker) alınmadı.

## Mac: kendi arayüzü (20 Kasım 2026)

Mac telefonun pencereye taşınmış hâli değildir; kodu `app/Mac/` altındadır ve yalnız `DefterMac`
hedefinde derlenir. Tokenlar ve yüzeyler aynıdır (`Theme.swift`, `Surfaces.swift`); yapı farklıdır.

| Yer | Ne durur |
|---|---|
| Kenar çubuğu (236) | Bölümler (Gün · Günlük · Notlar), koleksiyonlar (kaynak listesi), ay takvimi, durum + Ayarlar |
| Üst çubuk | Başlık (gün gezinimi), her yerde arama (⌘F), yazılı not (⌘N), kayıt (⇧⌘R), İkarus (⌘K) |
| **Gün** | Yazı · Kayıtlar · Çizelge (harita + duraklar) üç sütun yan yana; daralınca 2, sonra 1 (`MacLayout.dayColumns`) |
| **Günlük** | Solda süzgeç (metin, kişi, yer, etiket), sağda ay ay gün kartları ızgarası |
| **Notlar** | Tablo koleksiyonu: sıralanabilir tablo + yanda kayıt bölmesi. Sayfa koleksiyonu: liste + okuma bölmesi. PDF aynı bölmede |
| İkarus bölmesi (372) | Bölüm değil; her çalışma alanının yanında açılır, açık ekran bağlam çipi olur |

Sayfa itilmez, sütun açılır. Telefonun akış seçimi (A/B/C) ve sekmeleri Mac'te yoktur.
Ekran görüntüleri: `docs/ekranlar/mac/` (`-demo -macSnapshot <ad>`; ekrana gelmeyen pencereden alınır,
harita karoları bazen boş kalır).
