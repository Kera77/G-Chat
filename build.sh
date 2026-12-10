#!/bin/zsh
# Projekt generálása, Release build, telepítés a /Applications mappába.
set -euo pipefail
cd "$(dirname "$0")"

xcodegen generate
xcodebuild -project GoogleChat.xcodeproj -scheme GoogleChat -configuration Release \
  -derivedDataPath build -allowProvisioningUpdates -quiet build

APP="build/Build/Products/Release/Google Chat.app"
pkill -x "Google Chat" && sleep 1 || true
rm -rf "/Applications/Google Chat.app"
ditto "$APP" "/Applications/Google Chat.app"
# A build mappabeli példányt ne tartsa nyilván a rendszer (Dock, értesítések ne oda mutassanak).
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" || true
echo "Telepítve: /Applications/Google Chat.app"
