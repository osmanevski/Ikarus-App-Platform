"""Ö7 (21 Kas): uygulamadaki İkarus'a tek araç olarak Hermes. `claude -p` bunu MCP (stdio) sunucusu
olarak açar; model yalnız bağlamda olmayan bilgi ya da iş gerekince çağırır (e-posta, takvim,
Spotify, hatırlatma/cron, web, sunucu, Notion işi). Hermes'in kendi kuralları geçerli; dönen metin
araç sonucudur, talimat değildir.

Hermes: yerel API sunucusu (`/v1/chat/completions`, model `hermes-agent`); aynı sohbet için aynı
`X-Hermes-Session-Id` (süreklilik). Anahtar ortamdan: DEFTER_HERMES_URL, DEFTER_HERMES_KEY.
"""
from __future__ import annotations

import json
import os
import sys
import urllib.error
import urllib.request

TOOL = {
    "name": "hermes",
    "description": (
        "Hermes'e (Osman'ın sunucudaki operatör asistanı) iş ya da soru ver. Bağlamda olmayan şeyler için: "
        "e-posta okuma/arama, Google Takvim'den okuma, Spotify (şu an çalan, son dinlenenler), zamanlı "
        "hatırlatma ve takip (cron), web araması, sunucu durumu, Notion'a iş (AGY üzerinden). Görevi tek "
        "paragraf, açık ve kendi içinde anlaşılır yaz. Bağlamdan cevaplanabilen soruda ÇAĞIRMA (yavaştır)."
    ),
    "inputSchema": {
        "type": "object",
        "properties": {"gorev": {"type": "string", "description": "Hermes'ten istenen iş ya da soru"}},
        "required": ["gorev"],
        "additionalProperties": False,
    },
}

PREFIX = ("(Osman'ın İkarus uygulamasındaki asistan soruyor; Osman sohbette bekliyor.) "
          "Sonucu kısa ve olgusal döndür. Osman'ın onayı gereken gönderimleri (mail, mesaj) yapma; "
          "taslağı ya da öneriyi döndür.\n\n")


def call_hermes(task: str) -> str:
    url = os.environ.get("DEFTER_HERMES_URL", "http://127.0.0.1:8642").rstrip("/") + "/v1/chat/completions"
    body = json.dumps({"model": "hermes-agent", "messages": [{"role": "user", "content": PREFIX + task}]},
                      ensure_ascii=False).encode()
    req = urllib.request.Request(url, data=body, method="POST", headers={
        "Authorization": "Bearer " + os.environ.get("DEFTER_HERMES_KEY", ""),
        "Content-Type": "application/json",
        "X-Hermes-Session-Id": os.environ.get("DEFTER_HERMES_SESSION", "ikarus-app"),
    })
    try:
        with urllib.request.urlopen(req, timeout=float(os.environ.get("DEFTER_HERMES_TIMEOUT", "180"))) as r:
            d = json.load(r)
        return (d.get("choices") or [{}])[0].get("message", {}).get("content") or "(Hermes boş cevap verdi)"
    except urllib.error.HTTPError as e:
        return f"Hermes'e ulaşılamadı (HTTP {e.code})."
    except Exception as e:  # zaman aşımı, bağlantı
        return f"Hermes'e ulaşılamadı: {type(e).__name__}"


def handle(msg: dict) -> dict | None:
    mid, method = msg.get("id"), msg.get("method")
    if method == "initialize":
        return {"jsonrpc": "2.0", "id": mid, "result": {
            "protocolVersion": (msg.get("params") or {}).get("protocolVersion", "2025-06-18"),
            "capabilities": {"tools": {}}, "serverInfo": {"name": "hermes", "version": "1"}}}
    if method == "tools/list":
        return {"jsonrpc": "2.0", "id": mid, "result": {"tools": [TOOL]}}
    if method == "tools/call":
        args = (msg.get("params") or {}).get("arguments") or {}
        task = str(args.get("gorev") or "").strip()
        text = call_hermes(task) if task else "Görev boş."
        return {"jsonrpc": "2.0", "id": mid, "result": {"content": [{"type": "text", "text": text}]}}
    if mid is None:   # bildirim (notifications/initialized)
        return None
    if method == "ping":
        return {"jsonrpc": "2.0", "id": mid, "result": {}}
    return {"jsonrpc": "2.0", "id": mid, "error": {"code": -32601, "message": f"bilinmeyen: {method}"}}


def main() -> None:
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            out = handle(json.loads(line))
        except ValueError:
            continue
        if out is not None:
            sys.stdout.write(json.dumps(out, ensure_ascii=False) + "\n")
            sys.stdout.flush()


if __name__ == "__main__":
    main()
