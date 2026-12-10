#!/bin/zsh
# Új kiadás a GitHubra: ./scripts/release.sh 1.2
# Verziót ír a project.yml-be, Release buildet készít, zipeli, SHA256SUMS.txt-t ír,
# commitol, taggel, pushol, és létrehozza a GitHub release-t. A Wingmate innen tölti le (Settings › Google Chat).
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:?Használat: scripts/release.sh <verzió>, pl. 1.2}"
[[ -z "$(git status --porcelain)" ]] || { echo "Előbb commitolj: a munkakönyvtár nem tiszta."; exit 1; }

sed -i '' -E "s/(CFBundleShortVersionString: )\"[^\"]*\"/\1\"$VERSION\"/" project.yml
BUILD=$(( $(sed -nE 's/.*CFBundleVersion: "([0-9]+)".*/\1/p' project.yml) + 1 ))
sed -i '' -E "s/(CFBundleVersion: )\"[0-9]+\"/\1\"$BUILD\"/" project.yml

xcodegen generate
xcodebuild -project GoogleChat.xcodeproj -scheme GoogleChat -configuration Release \
  -derivedDataPath build -allowProvisioningUpdates -quiet build

OUT="build/release"
rm -rf "$OUT" && mkdir -p "$OUT"
ZIP="Google-Chat-$VERSION.zip"
ditto -c -k --keepParent "build/Build/Products/Release/Google Chat.app" "$OUT/$ZIP"
(cd "$OUT" && shasum -a 256 "$ZIP" > SHA256SUMS.txt)

git add project.yml GoogleChat.xcodeproj
git commit -q -m "Release $VERSION"
git tag "v$VERSION"
git push -q origin HEAD "v$VERSION"
gh release create "v$VERSION" "$OUT/$ZIP" "$OUT/SHA256SUMS.txt" --title "Google Chat $VERSION" --notes "Google Chat $VERSION"
echo "RELEASED v$VERSION"
