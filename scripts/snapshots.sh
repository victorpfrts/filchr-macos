#!/bin/sh
# Capturas de tela de referência da interface.
#   scripts/snapshots.sh check    gera capturas novas e compara com Tests/Baseline/screens
#   scripts/snapshots.sh update   troca a linha de base pelas capturas atuais (revise as imagens antes de commitar)
set -e
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
SNAPSHOT_DIR="$OUT" swift test --filter Snapshot >/dev/null 2>&1 || true
case "$1" in
  check)  python3 scripts/compare_snapshots.py "$OUT" ;;
  update) for f in Tests/Baseline/screens/*.png; do cp "$OUT/$(basename "$f")" "$f"; done; echo "linha de base atualizada" ;;
  *) echo "uso: $0 check|update"; exit 2 ;;
esac
