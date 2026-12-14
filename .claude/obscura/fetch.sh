#!/usr/bin/env bash
# Read a page with Obscura. Fast by default (no post-load settle wait); if the
# result looks incomplete (under MIN_CHARS of text), it retries once with
# Obscura's normal adaptive wait (up to 5s) and keeps the longer result.
# Usage: fetch.sh <url> [markdown|text|links|html]   (default: markdown)
set -euo pipefail
URL="$1"; FMT="${2:-markdown}"; MIN_CHARS="${OBSCURA_MIN_CHARS:-1500}"
BIN="${OBSCURA_HOME:-$HOME/.obscura}/obscura"
[ -x "$BIN" ] || bash "$(dirname "$0")/setup.sh" >/dev/null
FAST=$("$BIN" fetch --dump "$FMT" --wait 0 "$URL" 2>/dev/null || true)
if [ "${#FAST}" -ge "$MIN_CHARS" ]; then printf '%s\n' "$FAST"; exit 0; fi
echo "[obscura] fast read looked incomplete (${#FAST} chars); retrying with settle wait" >&2
SLOW=$("$BIN" fetch --dump "$FMT" "$URL" 2>/dev/null || true)
if [ "${#SLOW}" -gt "${#FAST}" ]; then printf '%s\n' "$SLOW"; else printf '%s\n' "$FAST"; fi
