#!/usr/bin/env bash
# Tam kapı. Karar satırı çıkış kodundan türer: "QA: GEÇTİ — …" | "QA: KALDI — <adım>".
# Sandbox dışında koşar (swift build xcrun önbelleğine, codesign Keychain'e ihtiyaç duyar).
set -eo pipefail
cd "$(dirname "$0")/.."
adim="başlangıç"
trap 'echo "QA: KALDI — $adim"; exit 2' ERR

adim="olc";   bash scripts/olc.sh
adim="build"; swift build 2>&1 | tail -15
adim="test";  cikti=$(swift test 2>&1) || { echo "$cikti" | tail -40; false; }
ozet=$(echo "$cikti" | grep -E "Executed [0-9]+ tests?, with [0-9]+ failures" | tail -1 | sed 's/^[[:space:]]*//')
[ -n "$ozet" ] || { echo "$cikti" | tail -20; adim="test (özet satırı yok)"; false; }
adim="paket"; bash scripts/bundle.sh | tail -3
adim="imza";  codesign --verify --strict build/Havada.app
trap - ERR
echo "QA: GEÇTİ — $ozet"
