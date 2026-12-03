#!/bin/zsh
# Builds Minutes in Release and installs it in ~/Applications.
#
#   scripts/build.sh          build and install
#   scripts/build.sh --open   build, install and launch
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
# The build goes in a .noindex folder, which Spotlight skips, so the built
# copy doesn't show up as a second Minutes next to the installed one.

xcodebuild -project Minutes.xcodeproj -scheme Minutes -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData.noindex -quiet build

app=build/DerivedData.noindex/Build/Products/Release/Minutes.app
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
# Forget the built copy, so macOS lists and opens only the installed one.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$PWD/$app" 2>/dev/null || true
echo "Installed $target"

if [[ "${1:-}" == "--open" ]]; then
  open "$target"
fi
