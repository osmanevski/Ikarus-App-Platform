#!/usr/bin/env bash
# Demo kipte ekran görüntüleri: dört görünüm × beş sekme + öteki ana ekranlar (TASARIM §0, §8).
# Kullanım: tools/screenshots.sh <UDID> [çıktı klasörü]
# Uygulama önce kurulmuş olmalı (xcodebuild -scheme Defter … build; xcrun simctl install).
# İlk kare demo veride geç gelir: WAIT (varsayılan 22 sn) kadar beklenir.
set -euo pipefail
UDID="${1:?UDID}"; OUT="${2:-$(dirname "$0")/../docs/ekranlar/sade-cam}"
BID=com.osmanevski.defter
mkdir -p "$OUT"
shot() { # ad stil renk ic arka akış ek-argümanlar...
  local name=$1 stil=$2 renk=$3 ic=$4 arka=$5 flow=$6; shift 6
  [ -n "${ONLY:-}" ] && [[ "$name" != *"$ONLY"* ]] && return 0
  xcrun simctl terminate "$UDID" $BID >/dev/null 2>&1 || true
  xcrun simctl launch "$UDID" $BID -demo -flow "$flow" -stil "$stil" -renk "$renk" -ic "$ic" -arka "$arka" "$@" >/dev/null
  sleep "${WAIT:-22}"
  local f="$OUT/$name.jpg"
  xcrun simctl io "$UDID" screenshot --type=jpeg "$f" >/dev/null 2>&1
  sips -Z 1300 "$f" >/dev/null 2>&1
  echo "$f"
}
# görünüm adı : stil renk ic arka
LOOKS=("sade-kahve-acik:sade kahve acik yok" "sade-lacivert-koyu:sade lacivert koyu yok"
       "cam-zeytin-acik:cam zeytin acik yok" "cam-kizkulesi:cam kahve koyu kizkulesi")
for entry in "${LOOKS[@]}"; do
  n=${entry%%:*}; read -r stil renk ic arka <<<"${entry#*:}"
  for tab in today notes timeline journal; do shot "$n-$tab" $stil $renk $ic $arka B -tab $tab; done
  shot "$n-ask" $stil $renk $ic $arka B -tab ask -askDemo
done
# Öteki ekranlar: bir açık Sade, bir fotoğraflı Cam.
for entry in "sade-kahve-acik:sade kahve acik yok" "cam-kizkulesi:cam kahve koyu kizkulesi"; do
  n=${entry%%:*}; read -r stil renk ic arka <<<"${entry#*:}"
  shot "$n-akisA"      $stil $renk $ic $arka A
  shot "$n-akisC"      $stil $renk $ic $arka C
  shot "$n-koleksiyon" $stil $renk $ic $arka B -tab notes -openCollection kitaplar
  shot "$n-dersler"    $stil $renk $ic $arka B -tab notes -openCollection ders
  shot "$n-not"        $stil $renk $ic $arka B -tab notes -openPdf note
  shot "$n-gun"        $stil $renk $ic $arka B -tab journal -openDay -1
  shot "$n-ayarlar"    $stil $renk $ic $arka B -tab settings
done
