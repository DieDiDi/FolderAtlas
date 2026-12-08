#!/bin/zsh
set -eu
cd "$(dirname "$0")"
bundle="目录集.app/Contents"
mkdir -p "$bundle/MacOS" "$bundle/Resources"
swiftc -swift-version 5 -O -target "$(uname -m)-apple-macos14.0" -module-cache-path "${TMPDIR:-/tmp}/FolderAtlasSwiftCache" Sources/*.swift -o "$bundle/MacOS/FolderAtlas"
cp Info.plist "$bundle/"
cp Resources/FolderAtlas.icns "$bundle/Resources/"
codesign --force --sign - "目录集.app"
