#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out=.build/release
opts=(-D RELEASE)
if [[ "${1:-}" == "--ui-test" ]]; then
    out=.build/ui
    opts=(-D TESTING Tests/Window.swift)
fi
app="$out/VanishCam.app"
base="$app/Contents"
id=local.oshi.VanishCam.Camera
sys="$base/Library/SystemExtensions/$id.systemextension/Contents"
mkdir -p "$sys/MacOS" "$base/MacOS" "$base/Resources"
cp Resources/* "$base/Resources/"
cp Info.plist "$base/"
cp Camera/Info.plist "$sys/"
flags=(-mmacosx-version-min=14 -fobjc-arc -O2)
clang "${flags[@]}" -c Camera/Bridge.m -o "$out/Bridge.o"
clang "${flags[@]}" Camera/Camera.m -framework CoreVideo -framework CoreAudio -framework Foundation -framework CoreMediaIO -framework CoreMedia -o "$sys/MacOS/$id"
swiftc -swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path .build/swift-cache -O -whole-module-optimization "${opts[@]}" -parse-as-library -import-objc-header Camera/Bridge.h Sources/*.swift "$out/Bridge.o" -framework SystemExtensions -framework CoreMediaIO -framework Security -o "$base/MacOS/VanishCam"
codesign --force -s - "$sys/.."
codesign --force -s - "$app"
codesign --verify --deep --strict "$app"
du -sh "$app"
if [[ "${1:-}" == "--ui-test" ]]; then
    "$base/MacOS/VanishCam" --ui-test
fi
