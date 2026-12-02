#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

if [[ "$(uname -s)" != Darwin ]]; then
    echo 'Run this builder on your Mac.' >&2
    exit 1
fi
if ! xcode-select -p >/dev/null 2>&1; then
    echo 'Install Apple’s Command Line Tools, then run this file again.'
    xcode-select --install
    exit 1
fi

app="$PWD/Keyboard Light.app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/Info.plist"
xcrun clang -Wall -Wextra -Wno-unused-parameter -O2 -fobjc-arc -fblocks \
    -mmacosx-version-min=12.0 -framework Cocoa -framework ApplicationServices \
    KeyboardLight.m -o "$app/Contents/MacOS/KeyboardLight"
codesign --force --sign - "$app"
open -R "$app"
echo 'Built Keyboard Light.app. Move it to Applications before opening it.'
