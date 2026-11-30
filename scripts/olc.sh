#!/usr/bin/env bash
# Hızlı ölçüm (≤30 sn). Karar satırı çıkış kodundan türer: "OLC: GEÇTİ" | "OLC: KALDI".
# xcrun kullanmaz (sandbox'ta xcrun önbelleği yazılamıyor); swift-frontend doğrudan çağrılır.
set -eo pipefail
cd "$(dirname "$0")/.."
trap 'echo "OLC: KALDI (betik hatası, satır $LINENO)"; exit 2' ERR
kaldi=0
hata() { echo "olc: KURAL — $*"; kaldi=1; }
# Eşleşme sayısı; grep'in "eşleşme yok" çıkış kodu (1) hata sayılmaz.
say() { { grep -rnE "$1" "$2" || true; } | wc -l | tr -d ' '; }

TC="$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain/usr/bin"
dosyalar=()
while IFS= read -r f; do dosyalar+=("$f"); done < <(find Sources Tests -name '*.swift' 2>/dev/null | sort)

if [ "${#dosyalar[@]}" -gt 0 ]; then
  if ! "$TC/swift-frontend" -parse "${dosyalar[@]}" 2>&1 | tail -20; then hata "sözdizimi hatası"; fi
fi

# Kural sayaçları: HavadaCore saf mantık kalır
if [ -d Sources/HavadaCore ]; then
  n=$(say '^[[:space:]]*(@preconcurrency[[:space:]]+)?import[[:space:]]+(AppKit|Cocoa|AVFoundation|Vision|CoreGraphics|ApplicationServices|Carbon|CoreMedia|QuartzCore)' Sources/HavadaCore)
  [ "$n" = 0 ] || hata "HavadaCore saf kalmalı: $n yasak import"
  n=$(say 'Date\(\)|[^A-Za-z]sleep\(|DispatchQueue|CACurrentMediaTime|ProcessInfo\.processInfo\.systemUptime' Sources/HavadaCore)
  [ "$n" = 0 ] || hata "HavadaCore duvar saati/iş parçacığı kullanmaz: $n eşleşme (zaman kare damgasından okunur)"
fi

trap - ERR
if [ "$kaldi" = 0 ]; then echo "OLC: GEÇTİ (${#dosyalar[@]} swift dosyası)"; else echo "OLC: KALDI"; exit 2; fi
