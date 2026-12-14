#!/bin/bash
# Compila TurboMac.app con Xcode (Universal: Apple Silicon + Intel).
#   ./build.sh          → build/TurboMac.app universale (Release)
#   FAST=1 ./build.sh   → solo l'architettura di questo Mac (più veloce, per le prove)
# Si può anche aprire TurboMac.xcodeproj in Xcode e premere ▶︎.
set -euo pipefail
cd "$(dirname "$0")"

ARCHS="arm64 x86_64"
[[ "${FAST:-0}" == "1" ]] && ARCHS="$(uname -m)"

echo "▸ Compilo con Xcode ($ARCHS)…"
xcodebuild -project TurboMac.xcodeproj -scheme TurboMac -configuration Release \
  -destination "generic/platform=macOS" -derivedDataPath build/xcode \
  ARCHS="$ARCHS" ONLY_ACTIVE_ARCH=NO \
  CURRENT_PROJECT_VERSION="$(date +%Y%m%d%H%M)" \
  -quiet build

PRODUCT=build/xcode/Build/Products/Release/TurboMac.app
[[ -d "$PRODUCT" ]] || { echo "Compilazione non riuscita"; exit 1; }

rm -rf build/TurboMac.app
ditto "$PRODUCT" build/TurboMac.app
lipo -info build/TurboMac.app/Contents/MacOS/TurboMac
echo "✓ Pronto: build/TurboMac.app"
