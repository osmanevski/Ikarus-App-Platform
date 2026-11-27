#!/usr/bin/env bash
# Notlar ekranları, demo kip: Sade açık/koyu + Cam açık (RENK ve ARKA ile değişir).
# Kullanım: tools/screenshots-notlar.sh <UDID> [çıktı klasörü]
set -euo pipefail
UDID="${1:?UDID}"; OUT="${2:-$(dirname "$0")/../docs/ekranlar}"
BID=com.osmanevski.defter
PREFIX="${PREFIX:-notlar}"
mkdir -p "$OUT"
shot() { # ad açık/koyu stil ek-argümanlar...
  local name=$1 mode=$2 theme=$3; shift 3
  local ic=acik; [ "$mode" = dark ] && ic=koyu
  [ -n "${ONLY:-}" ] && [ "$ONLY" != "$name" ] && [ "${PREFIX:-}" != sor ] && return 0
  xcrun simctl terminate "$UDID" $BID >/dev/null 2>&1 || true
  xcrun simctl launch "$UDID" $BID -flow B -stil "$theme" -ic "$ic" -renk "${RENK:-kahve}" -arka "${ARKA:-yok}" "$@" -demo >/dev/null
  sleep "${WAIT:-3}"
  local f="$OUT/$PREFIX-$name-$theme-$mode.png"
  # Yük altında ilk kare geç gelir: içerik görünene dek (en çok ~40 sn) yeniden çek.
  for _ in $(seq 1 20); do
    xcrun simctl io "$UDID" screenshot --type=png "$f" >/dev/null 2>&1
    python3 -W ignore -c "import sys;from PIL import Image;im=Image.open(sys.argv[1]).convert('L').resize((60,130));sys.exit(0 if len(set(im.getdata()))>60 else 1)" "$f" && break
    sleep 2
  done
  sleep "${SETTLE:-1}"; xcrun simctl io "$UDID" screenshot --type=png "$f" >/dev/null 2>&1
  echo "$f"
}
for combo in ${COMBOS:-"light-sade" "dark-sade" "light-cam"}; do
  combo=${combo/-/ }
  set -- $combo; mode=$1; theme=$2
  shot ana        $mode $theme -tab notes
  shot koleksiyon $mode $theme -tab notes -openCollection kitaplar -status Planlandı
  shot not        $mode $theme -tab notes -openNote ders
  shot gunluk     $mode $theme -tab journal
  shot gun        $mode $theme -tab journal -openDay -6
  if [ -n "${SOR:-}" ]; then
    PREFIX=sor shot kompozitor $mode $theme -tab notes -openNote kitaplar -askOpen
    PREFIX=sor shot cevap      $mode $theme -tab notes -openNote kitaplar -askBar "Bu kitabı ne zaman okumaya başlamıştım?"
  fi
done
