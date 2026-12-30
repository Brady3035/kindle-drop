#!/bin/sh
# Builds Kindle Drop into ~/Applications
set -e
cd "$(dirname "$0")"
APP="$HOME/Applications/Kindle Drop.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 main.swift -o "$APP/Contents/MacOS/KindleDrop"
cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns helper.py "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
touch "$APP"
echo "Built $APP"
