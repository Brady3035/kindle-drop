#!/bin/bash
# Builds a self-contained Apple Silicon app and "dist/Kindle Drop.dmg" for sharing.
set -e
cd "$(dirname "$0")"
CAL=/Applications/calibre.app
rm -rf dist; mkdir -p dist/dmg
APP="dist/dmg/Kindle Drop.app"; C="$APP/Contents"
mkdir -p "$C/MacOS" "$C/Resources/source" "$C/Helpers"
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 main.swift -o "$C/MacOS/KindleDrop"
cp Info.plist "$C/"; cp AppIcon.icns helper.py "$C/Resources/"
cp main.swift helper.py Info.plist icon.swift ./*.sh READ-ME.txt GPL-3.0.txt ../LICENSE "$C/Resources/source/"

# calibre, minus the parts that converting and sending never touch
H="$C/Helpers/calibre.app"
ditto --arch arm64 "$CAL" "$H"
rm -rf "$H/Contents/_CodeSignature" "$H/Contents/CodeResources" \
  "$H/Contents/Resources/espeak-ng-data" "$H/Contents/Resources/Assets.car"
F="$H/Contents/Frameworks"
rm -rf "$F"/QtWebEngine*.framework "$F"/libonnxruntime* "$F"/QtSpatialAudio.framework
find "$H" -name '*WebEngine*' -prune -exec rm -rf {} +
# (ebook-viewer.app has to stay: calibre's background worker is nested inside it)
find "$H" -name Assets.car -type f -delete
find "$H" -type d -name SharedSupport -path "*headless.app*" -prune -exec rm -rf {} +
# Their own identities and no file types, so macOS never offers them as EPUB readers
find "$H" -name Info.plist -path '*.app/Contents/Info.plist' -type f | while IFS= read -r P; do
  id=$(plutil -extract CFBundleIdentifier raw "$P" 2>/dev/null || echo helper)
  plutil -replace CFBundleIdentifier -string "local.kindledrop.$id" "$P"
  for k in CFBundleDocumentTypes CFBundleURLTypes UTExportedTypeDeclarations; do plutil -remove $k "$P" >/dev/null 2>&1 || true; done
done

# Sign inside out (ad hoc)
find "$H" -type f \( -name '*.dylib' -o -name '*.so' -o -perm +111 \) -print0 | while IFS= read -r -d '' f; do
  if file -b "$f" | grep -q Mach-O; then codesign --force --sign - "$f" 2>/dev/null || echo "sign: $f"; fi
done
find "$H" -depth \( -name '*.framework' -o -name '*.app' \) -exec codesign --force --sign - {} \; 2>&1 | grep -v 'replacing existing' || true
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP" && echo "signature ok"

# Never ship a copy that can't convert
W=$(mktemp -d); echo '<h1>Test</h1><p>Hello</p>' > "$W/t.html"
CALIBRE_CONFIG_DIRECTORY="$W/c" "$H/Contents/MacOS/ebook-convert" "$W/t.html" "$W/t.epub" >/dev/null
CALIBRE_CONFIG_DIRECTORY="$W/c" "$H/Contents/MacOS/ebook-convert" "$W/t.epub" "$W/t.azw3" >/dev/null
test -s "$W/t.azw3" && echo "conversion ok"; rm -rf "$W"

cp READ-ME.txt "dist/dmg/Read Me.txt"
ln -s /Applications dist/dmg/Applications
hdiutil create -quiet -volname "Kindle Drop" -srcfolder dist/dmg -format ULMO -ov "dist/Kindle Drop.dmg"
du -sh "$APP" "dist/Kindle Drop.dmg"
