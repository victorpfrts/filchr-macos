#!/bin/sh
# Monta dist/Filchr.app a partir do build de release, para uso local (sem conta Apple Developer).
#   scripts/build-app.sh                    usa o certificado "Apple Development" do chaveiro, se houver (permissões estáveis); senão, "ad hoc"
#   scripts/build-app.sh "Filchr Dev"       assina com um certificado próprio do Acesso às Chaves (a permissão se mantém)
set -e
cd "$(dirname "$0")/.."
# Assinatura estável: sem argumento, usa o certificado "Apple Development" do chaveiro (grátis). A identidade do app não muda entre builds, então o macOS
# não pede as permissões de novo (Calendário, Automação etc.). Sem certificado, cai na assinatura ad hoc ("-"), que muda a cada build.
IDENTITY="${1:-$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -1)}"
IDENTITY="${IDENTITY:--}"
swift build -c release >/dev/null
APP=dist/Filchr.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Filchr "$APP/Contents/MacOS/Filchr"
cp Assets/Filchr.icns "$APP/Contents/Resources/Filchr.icns"
# Recursos de pacotes (hoje: os shaders Metal do SwiftTerm, só usados se o renderizador Metal for pedido) e os avisos de licença de terceiros.
for b in .build/release/*.bundle; do [ -d "$b" ] && cp -R "$b" "$APP/Contents/Resources/"; done
cp THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/THIRD_PARTY_NOTICES.md"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Filchr</string>
  <key>CFBundleDisplayName</key><string>Filchr</string>
  <key>CFBundleIdentifier</key><string>com.victorfrts.filchr</string>
  <key>CFBundleExecutable</key><string>Filchr</string>
  <key>CFBundleIconFile</key><string>Filchr</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.9.0</string>
  <key>CFBundleVersion</key><string>$(git rev-list --count HEAD 2>/dev/null || echo 1)</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>O Filchr controla o Spotify para mostrar e comandar a música.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>O Filchr mostra sua próxima reunião no notch.</string>
  <key>NSRemindersFullAccessUsageDescription</key><string>O Filchr cria e mostra lembretes a partir das suas notas.</string>
</dict></plist>
PLIST
codesign --force --sign "$IDENTITY" "$APP"
codesign -dv "$APP" 2>&1 | grep -E "Identifier|Signature|TeamIdentifier|Authority" || true
echo "pronto: $APP"
