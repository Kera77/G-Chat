#!/bin/zsh
# Új kiadás: ./scripts/release.sh 1.2
# Verziót ír a project.yml-be, commitol, taggel és pushol; a GitHub Actions (release.yml) buildel,
# a „Dynotch Self-Signed” tanúsítvánnyal aláír, és létrehozza a release-t. A Wingmate innen tölti le.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:?Használat: scripts/release.sh <verzió>, pl. 1.2}"
[[ -z "$(git status --porcelain)" ]] || { echo "Előbb commitolj: a munkakönyvtár nem tiszta."; exit 1; }

sed -i '' -E "s/(CFBundleShortVersionString: )\"[^\"]*\"/\1\"$VERSION\"/" project.yml
BUILD=$(( $(sed -nE 's/.*CFBundleVersion: "([0-9]+)".*/\1/p' project.yml) + 1 ))
sed -i '' -E "s/(CFBundleVersion: )\"[0-9]+\"/\1\"$BUILD\"/" project.yml
xcodegen generate -q

git add project.yml GoogleChat.xcodeproj Config
git commit -q -m "Release $VERSION"
git tag "v$VERSION"
git push -q origin HEAD "v$VERSION"
echo "PUSHED v$VERSION – a release a GitHub Actionsben készül: gh run watch -R Kera77/G-Chat"
