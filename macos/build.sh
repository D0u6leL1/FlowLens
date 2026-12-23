#!/bin/bash
set -e
cd "$(dirname "$0")"
target="FlowLens.app"
opts=()
if [ "$#" -gt 0 ] && [ "$1" = test ]; then
target="FlowLensTest.app"
opts+=(-DFLOW_TEST)
fi
mkdir -p "$target/Contents/MacOS" "$target/Contents/Resources"
clang -fobjc-arc -framework Cocoa -O2 Icon.m -o make-icon
./make-icon
cp FlowLens.icns "$target/Contents/Resources/"
cp index.html "$target/Contents/Resources/"
cp Info.plist "$target/Contents/"
if [ "$target" = FlowLensTest.app ];then
plutil -replace CFBundleIdentifier -string local.flowlens.smoke "$target/Contents/Info.plist"
fi
clang -fobjc-arc -Wall -O2 -arch x86_64 -arch arm64 -mmacosx-version-min=13.0 -framework Cocoa -framework WebKit -lcurl "${opts[@]}" App.m Monitor.m -o "$target/Contents/MacOS/FlowLens"
codesign -fs - --timestamp=none "$target"
codesign --verify --strict --verbose=2 "$target"
