#!/usr/bin/env bash
# install.sh — symlink wifi-mode into ~/.local/bin.
set -euo pipefail

SRC="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
BIN="${HOME}/.local/bin"

mkdir -p "$BIN"
chmod +x "$SRC/wifi-mode"
ln -sfn "$SRC/wifi-mode" "$BIN/wifi-mode"

echo "installed:"
ls -l "$BIN/wifi-mode"

case ":$PATH:" in
  *":$BIN:"*) echo "ok  $BIN is on PATH — run: wifi-mode status" ;;
  *)          echo "note  add to PATH:  export PATH=\"$BIN:\$PATH\"" ;;
esac
