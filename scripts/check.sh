#!/bin/zsh
# Builds Tools/minutes-check from the app's model and processing code, makes
# test speech with `say`, and runs transcription and naming on it.
#
#   scripts/check.sh            Norwegian and English tests
#   scripts/check.sh file.m4a   your own file (add a locale: file.m4a en-GB)
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

out=build/check
mkdir -p "$out"
xcrun swiftc -parse-as-library -O -target arm64-apple-macos26.0 \
  Minutes/Model/Recording.swift Minutes/Processing/*.swift Tools/minutes-check.swift \
  -o "$out/minutes-check"

if [[ $# -ge 1 ]]; then
  "$out/minutes-check" --locale "${2:-auto}" --mic "$1"
  exit
fi

duration() { afinfo "$1" | awk '/estimated duration/ {print $3}'; }
ms() { printf '%.0f' "$(( $1 * 1000 ))"; }

echo "== 1. Norwegian, one microphone track"
say -v Nora -o "$out/nb.aiff" "Hei alle sammen, og takk for at dere kom. I dag skal vi gå gjennom planen for sommersesongen. Kafeen trenger to ekstra folk i juli og august, og vi må bestemme åpningstidene for butikken. Jeg foreslår at vi åpner klokka ti hver dag fra midten av juni. Hva tenker dere om det? [[slnc 2500]] Ja, det høres fornuftig ut. Men vi bør vente med å bestille varer til vi vet hvor mange gjester som har booket husene. Kan Kari sjekke tallene før fredag?"
"$out/minutes-check" --locale auto --mic "$out/nb.aiff"

echo
echo "== 2. English online meeting: microphone + other apps, other side also heard through the speakers"
me1="Hi both, thanks for making time. I wanted to talk about the new booking page for the website."
them1="Sure. We looked at the numbers, and most guests book from their phones in the evening."
me2="That matches what I see. So the date picker has to work well on a small screen."
them2="Agreed. We can have a first version ready for testing next Friday."
say -v Daniel -o "$out/me1.aiff" "$me1"
say -v Flo -o "$out/them1.aiff" "$them1"
say -v Daniel -o "$out/me2.aiff" "$me2"
d_me1=$(duration "$out/me1.aiff"); d_them1=$(duration "$out/them1.aiff"); d_me2=$(duration "$out/me2.aiff")
gap=0.8
# Microphone: my lines, plus the other side's first line picked up from the speakers.
say -v Daniel -o "$out/mic.aiff" "$me1 [[slnc $(ms $gap)]] $them1 [[slnc $(ms $gap)]] $me2"
# Other apps: the other side, at the same moments.
say -v Flo -o "$out/system.aiff" "[[slnc $(ms $(( d_me1 + gap )))]] $them1 [[slnc $(ms $(( gap + d_me2 + gap )))]] $them2"
"$out/minutes-check" --locale auto --mic "$out/mic.aiff" --system "$out/system.aiff"
