#!/bin/sh
# Teste de fumaça do app EMPACOTADO: monta o .app, copia para um lugar sem relação com o diretório de build e abre um terminal de verdade
# de dentro dele (`Filchr selftest`). Pega o que o `swift test` não pega: recurso que faltou no pacote, caminho do build embutido no binário.
#   scripts/smoke-app.sh
set -e
cd "$(dirname "$0")/.."
scripts/build-app.sh >/dev/null
test -f dist/Filchr.app/Contents/Resources/THIRD_PARTY_NOTICES.md || { echo "FALTOU: THIRD_PARTY_NOTICES.md no pacote"; exit 1; }
TMP=$(mktemp -d)
cp -R dist/Filchr.app "$TMP/Filchr.app"
echo "executando de $TMP (fora do diretório de build)"
env -i HOME="$HOME" USER="$USER" SHELL="${SHELL:-/bin/zsh}" LANG="${LANG:-pt_BR.UTF-8}" PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin" "$TMP/Filchr.app/Contents/MacOS/Filchr" selftest
rm -rf "$TMP"
