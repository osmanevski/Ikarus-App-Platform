#!/usr/bin/env bash
# Yalnız yerel geliştirme: 127.0.0.1:8787, token `dev-token`. Sunucuda KULLANMA.
set -euo pipefail
cd "$(dirname "$0")"
export DEFTER_TOKEN="${DEFTER_TOKEN:-dev-token}"
export DEFTER_DATA="${DEFTER_DATA:-$PWD/.data}"
export DEFTER_TRANSCRIBER="${DEFTER_TRANSCRIBER:-fake}"
export DEFTER_ENGINE="${DEFTER_ENGINE:-stub}"
uv run python scripts/demo_seed.py --if-empty
exec uv run uvicorn defter.app:create_app --factory --host 127.0.0.1 --port "${DEFTER_PORT:-8787}"
