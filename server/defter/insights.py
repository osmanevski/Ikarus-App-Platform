"""Günlüğün özet sayıları (v1.8, Apple Günlük'ün "Insights" kalıbı).

Uygulama günlüğü sayfa sayfa yüklediği için sayılar sunucuda, bütün depodan çıkar:
yazılan gün, bu yıl yazılan gün, şu anki ve en uzun seri, toplam sözcük, gezilen yer,
kayıt ve fotoğraf sayısı.

Seri: art arda yazılmış günler. Bugün henüz yazılmadıysa seri dünden geriye sayılır
(gün bitmeden seri kırılmış sayılmaz).
"""
from __future__ import annotations

import re
from datetime import date, timedelta

WORD = re.compile(r"[^\W_]+(?:['’][^\W_]+)*", re.UNICODE)


def words(text: str) -> int:
    return len(WORD.findall(text or ""))


def streaks(days: set[date], today: date) -> tuple[int, int]:
    """(şu anki seri, en uzun seri)."""
    longest = run = 0
    prev = None
    for d in sorted(days):
        run = run + 1 if prev is not None and d - prev == timedelta(days=1) else 1
        longest = max(longest, run)
        prev = d
    start = today if today in days else today - timedelta(days=1)
    current = 0
    while start in days:
        current += 1
        start -= timedelta(days=1)
    return current, longest


def compute(docs: dict, today: date, places: int, entries: int, photos: int) -> dict:
    """`docs`: gün (ISO) → JournalDoc (boş olmayanlar)."""
    written = {date.fromisoformat(k) for k in docs}
    current, longest = streaks(written, today)
    return {
        "days_written": len(written),
        "days_this_year": sum(1 for d in written if d.year == today.year),
        "streak_current": current,
        "streak_longest": longest,
        "words": sum(words(d.body_md) for d in docs.values()),
        "places": places,
        "entries": entries,
        "photos": photos,
        "first_day": min(written).isoformat() if written else None,
        "today_written": today in written,
    }
