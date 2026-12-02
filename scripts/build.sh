#!/bin/zsh
# Builds Minutes in Release and installs it in ~/Applications.
#
#   scripts/build.sh          build and install
#   scripts/build.sh --open   build, install and launch
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

xcodebuild -project Minutes.xcodeproj -scheme Minutes -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData -quiet build

app=build/DerivedData/Build/Products/Release/Minutes.app
target="$HOME/Applications/Minutes.app"

# Quit a running copy first. Minutes finishes its audio files when it quits,
# so a recording in progress is kept.
if pgrep -xq Minutes; then
  osascript -e 'tell application id "io.github.codeingreindeeer.Minutes" to quit' || true
  for _ in {1..20}; do pgrep -xq Minutes || break; sleep 0.25; done
fi

mkdir -p "$HOME/Applications"
rm -rf "$target"
ditto "$app" "$target"
echo "Installed $target"

if [[ "${1:-}" == "--open" ]]; then
  open "$target"
fi
