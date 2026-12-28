#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="PALM.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
if [ -f Triki.icns ]; then cp Triki.icns "$app/Contents/Resources/"; fi
cp blender/palm_blender.py "$app/Contents/Resources/"
swiftc -parse-as-library -swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path "$PWD/ModuleCache" -O src/*.swift -o "$app/Contents/MacOS/PALM"
# macOS ties permissions such as Accessibility to the signature. A certificate of your own,
# named "PALM Local", keeps them across rebuilds; without it the app is signed ad hoc.
identity="-"
if security find-identity -p codesigning | grep -q '"PALM Local"'; then identity="PALM Local"; fi
codesign --force --sign "$identity" "$app"
codesign --verify --deep --strict --verbose=2 "$app"
