#!/usr/bin/env bash
# build/Havada.app üretir. Sabit imza kimliği kullanır: TCC (Kamera, Erişilebilirlik) izinleri
# ad-hoc imzada her derlemede sıfırlanır (cdhash'e bağlanır); sertifikalı imzada kalır.
set -eo pipefail
cd "$(dirname "$0")/.."
swift build -c release 2>&1 | tail -5
APP="$PWD/build/Havada.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Havada" "$APP/Contents/MacOS/Havada"
cp Resources/Info.plist "$APP/Contents/Info.plist"

KIMLIK="${HAVADA_IMZA:-Apple Development}"
if security find-identity -v -p codesigning | grep -q "$KIMLIK"; then
  codesign --force --sign "$KIMLIK" --identifier dev.ssilistre.havada "$APP"
  echo "paket: imzalandı ($KIMLIK) → $APP"
else
  codesign --force --sign - --identifier dev.ssilistre.havada "$APP"
  echo "paket: UYARI ad-hoc imza — izinler her derlemede yeniden istenir → $APP"
fi
