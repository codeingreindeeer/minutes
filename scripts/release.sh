#!/bin/zsh
# Publishes a new version of Minutes on GitHub: sets the version, builds a
# Release copy, zips it, commits and tags the version, pushes, and creates a
# GitHub release with the zip. The app's update check finds that release.
#
#   scripts/release.sh 1.1            release notes written by GitHub from the commits
#   scripts/release.sh 1.1 notes.md   your own release notes
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

version="${1:-}"
notes="${2:-}"
project=Minutes.xcodeproj/project.pbxproj

fail() { echo "release: $1" >&2; exit 1; }

[[ "$version" =~ '^[0-9]+\.[0-9]+(\.[0-9]+)?$' ]] || fail "give a version like 1.1 or 1.1.2"
[[ -z "$notes" || -f "$notes" ]] || fail "no such notes file: $notes"
[[ "$(git branch --show-current)" == main ]] || fail "switch to main first"
[[ -z "$(git status --porcelain)" ]] || fail "commit or stash your changes first"
git fetch --quiet origin main
[[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || fail "main isn't in step with GitHub; pull or push first"
! git rev-parse --quiet --verify "refs/tags/v$version" >/dev/null || fail "v$version is already tagged"

current=$(sed -n 's/.*MARKETING_VERSION = \(.*\);/\1/p' "$project" | head -1)
newest=$(printf '%s\n%s\n' "$current" "$version" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)
[[ "$version" != "$current" && "$newest" == "$version" ]] || fail "$version isn't newer than $current"

build=$(( $(sed -n 's/.*CURRENT_PROJECT_VERSION = \([0-9]*\);/\1/p' "$project" | head -1) + 1 ))
sed -i '' \
  -e "s/MARKETING_VERSION = [^;]*;/MARKETING_VERSION = $version;/" \
  -e "s/CURRENT_PROJECT_VERSION = [^;]*;/CURRENT_PROJECT_VERSION = $build;/" \
  "$project"

echo "Building Minutes $version ($build)…"
xcodebuild -project Minutes.xcodeproj -scheme Minutes -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData.noindex -quiet build

app=build/DerivedData.noindex/Build/Products/Release/Minutes.app
built=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")
[[ "$built" == "$version" ]] || fail "the app says it is $built, not $version"

zip="build/release/Minutes-$version.zip"
mkdir -p build/release
rm -f "$zip"
ditto -c -k --keepParent "$app" "$zip"
# Forget the built copy, so macOS lists and opens only the installed one.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$PWD/$app" 2>/dev/null || true

git commit --quiet -am "Minutes $version"
git tag "v$version"
git push --quiet origin main "v$version"

if [[ -n "$notes" ]]; then
  gh release create "v$version" "$zip" --title "Minutes $version" --notes-file "$notes"
else
  gh release create "v$version" "$zip" --title "Minutes $version" --generate-notes
fi
