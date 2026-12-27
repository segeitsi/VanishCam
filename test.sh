#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build/test-render.app/Contents/{MacOS,Resources}
cp Resources/* .build/test-render.app/Contents/Resources/
cp Info.plist .build/test-render.app/Contents/
swiftc -swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path .build/swift-cache -parse-as-library -O Sources/Effects.swift Sources/Capture.swift Tests/Checks.swift Tests/Entry.swift -o .build/test-render.app/Contents/MacOS/VanishCam

.build/test-render.app/Contents/MacOS/VanishCam
bash build.sh --ui-test
