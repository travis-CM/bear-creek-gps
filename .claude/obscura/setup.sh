#!/usr/bin/env bash
# Installs Obscura (open-source AI-agent browser) and verifies its checksum.
# Usage: source <(curl -sSL https://raw.githubusercontent.com/travis-CM/obscura-setup/main/setup.sh)  OR  bash setup.sh
# To update: change VERSION and SHA256 below (from the release's SHA256SUMS file).
set -euo pipefail
VERSION="v0.2.8"
SHA256="f651a7f478affbc386d2b1a64b8583893b7d81760fb00de7b1ce75a7f8c244ec"   # obscura-x86_64-linux.tar.gz
DEST="${OBSCURA_HOME:-$HOME/.obscura}"
BIN="$DEST/obscura"

if [ -x "$BIN" ] && "$BIN" --version 2>/dev/null | grep -q "${VERSION#v}"; then
  echo "Obscura $VERSION already installed at $BIN"
else
  mkdir -p "$DEST"; TMP="$(mktemp -d)"
  curl -sSL -o "$TMP/o.tgz" "https://github.com/h4ckf0r0day/obscura/releases/download/$VERSION/obscura-x86_64-linux.tar.gz"
  echo "$SHA256  $TMP/o.tgz" | sha256sum -c - >/dev/null || { echo "CHECKSUM MISMATCH - aborting"; rm -rf "$TMP"; exit 1; }
  tar xzf "$TMP/o.tgz" -C "$DEST"; rm -rf "$TMP"
  echo "Obscura $VERSION installed at $BIN (checksum verified)"
fi

# Built-in web search (Keenable, free, no account)
export OBSCURA_WEB_SEARCH=keenable
export PATH="$DEST:$PATH"
