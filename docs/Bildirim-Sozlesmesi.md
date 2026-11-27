# Bildirim sözleşmesi (v1, 21 Kasım 2026)

İkarus uygulamasındaki **Bildirimler** sekmesi Telegram'daki mesaj akışını değil, durumu
gösterir: açık maddeler kart olarak durur, sorun düzelince kart kapanır, özetler kendi
şeridinde, boş tarama sonuçları kart olmaz. Telegram aynen çalışmaya devam eder; bu yol onun
yanına eklenir, yerine geçmez.

Üreticiler (Hermes'in cron işleri ve betikleri, `telegram-notify` çağıranlar, `mail-uyari`,
Mac'teki yedek bekçisi) Telegram'a yazdıkları her olay için **aynı anda** bu şablonu doldurur.

## Gönderme

Sunucuda ve Mac'te tek komut:

```bash
defter-bildir gonder --anahtar saglik:swap --kaynak saglik-kontrolu --tur sistem \
  --durum acik --seviye uyari --baslik "Swap %94 dolu" --yapilacak "Bellek kullanan süreçlere bak" \
  --metin "eşik %80"
```

ya da JSON'u stdin'den: `defter-bildir gonder --json - < olay.json`. Komut başarısız olursa
çıkış kodu 1 döner ama **Telegram gönderimini durdurmaz**; üretici bunu yok sayabilir.

Arka planda `POST /v1/bildirimler` (Bearer: `DEFTER_BILDIRIM_TOKEN`, yalnız bildirim
uçlarına açık).

## Şablon

| Alan | Zorunlu | Değer | Anlam |
|---|---|---|---|
| `anahtar` | evet | `kaynak:olay` biçiminde, ≤120 karakter, sabit | Aynı olayın her gönderimi aynı anahtarı taşır. Örn. `saglik:swap`, `mail-uyari:23`, `yedek:sunucu-restic`, `ozet:aksam:2026-11-21`, `ime:2026-11-21` |
| `kaynak` | evet | iş adı | `saglik-kontrolu`, `mail-uyari`, `sabah-ozeti`, `haftalik-degerlendirme`, `ime-tarama`, `film-platform`, `letterboxd`, `yedek-bekcisi`, `sunucu-restic-yedek`, `durum-raporu`, `hermes` … |
| `tur` | evet | `yapilacak` · `sistem` · `ozet` · `tarama` · `hermes` | Sekmedeki bölüm |
| `durum` | evet | `acik` · `cozuldu` · `bilgi` | `acik`: kart açık kalır. `cozuldu`: aynı anahtarlı açık kart kapanır. `bilgi`: tek seferlik kayıt (özet, tarama bulgusu) |
| `seviye` | hayır (`bilgi`) | `bilgi` · `uyari` · `hata` | Kartın rengi |
| `baslik` | evet | ≤120 karakter, tek satır | Kartın başlığı. Emoji ve "⚠️" gibi önekler koyma; seviye onu taşır |
| `yapilacak` | hayır | ≤200 karakter | Osman'ın yapması gereken tek cümle. Yalnız `yapilacak`/`sistem` için |
| `metin` | hayır | ≤4000 karakter, düz metin | Ayrıntı; özetin gövdesi burada |
| `baglanti` | hayır | https URL | Örn. Gmail iletisi |
| `eylemler` | hayır | `[{"id":"tamam","etiket":"Tamam"}]` | Kartın düğmeleri. Verilmezse `yapilacak` türünde tek "Tamam" düğmesi çıkar |
| `zaman` | hayır (şimdi) | ISO 8601, saat dilimli | Olayın zamanı |

### Kurallar

1. **Aynı olay, aynı anahtar.** Açık bir sorun her turda yeniden gönderilir; kart çoğalmaz,
   "kaç kez görüldü" sayacı artar ve metin güncellenir.
2. **Düzelince `cozuldu` gönder.** "✅ Düzeldi" mesajının karşılığı budur: aynı anahtar,
   `durum: cozuldu`. Kart "Çözüldü" bölümüne iner.
3. **Boş sonuç kart değildir.** "İME taraması: yeni ilan yok" gibi bir tur `tarama` türünde
   `durum: bilgi`, `seviye: bilgi` ve `baslik: "yeni ilan yok"` olarak gelir; uygulama bunu
   kart yapmaz, yalnız "son tarama" satırını günceller. Gerçek bulgu ayrı anahtarla gelir.
4. **Özetler** (`sabah-ozeti`, akşam özeti, `haftalik-degerlendirme`) `tur: ozet`,
   `durum: bilgi`, anahtar güne/haftaya özgü (`ozet:aksam:2026-11-21`), gövde `metin`'de.
5. **Hermes'in kendisi** (gateway kapandı/açıldı, provider hatası) `tur: hermes`. Kısa süren
   yeniden başlatma `bilgi`; 10 dakikadan uzun sürerse `acik` + `hata`, dönünce `cozuldu`.
   "Session reset" ve araç izleri ("📖 Reading…", "💻 terminal") **gönderilmez**.
6. Gizli bilgi yok: parola, token, tam e-posta gövdesi gönderilmez. Kişi adı ve tutar
   (abonelik) olabilir; uygulama yalnız Osman'ındır.

## Osman'ın eylemi geri döner

Uygulamada karta "Tamam" ya da başka bir düğmeyle dokunulunca kart kapanır ve eylem kaydedilir.
Üretici bunu çeker:

```bash
defter-bildir eylemler --kaynak mail-uyari --sonra 2026-11-21T00:00:00+03:00
# → her satır: {"anahtar":"mail-uyari:23","eylem":"tamam","zaman":"…"}
```

`mail-uyari` her turunda bunu okuyup kendi durumuna işler (`tamam 23` / `kullaniyorum 22`
ile aynı etki); böylece Telegram'daki hatırlatma da biter. Defter üreticinin aracını çalıştırmaz,
yalnız eylemi tutar.

## Sahiplik

- Defter (İkarus): uç noktalar, depo, `defter-bildir` komutu, uygulama sekmesi.
- Hermes: kendi üreticilerini şablona bağlar; `telegram-notify`, `mail-uyari`, cron betikleri,
  Mac yedek bekçisi.
