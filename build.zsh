#!/bin/zsh
set -eu
cd -- "${0:A:h}"
out="$PWD/.build"
app="$out/TokenBar.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
export MACOSX_DEPLOYMENT_TARGET=14.0
/usr/bin/clang -O2 -IVendor/zstd -c Sources/LogReader.c -o "$out/reader.o"
/usr/bin/clang -O2 -c Vendor/zstd/zstddeclib.c -o "$out/zstd.o"
/usr/bin/swiftc -target "$(uname -m)-apple-macosx14.0" -O -whole-module-optimization -import-objc-header Sources/LogReader.h \
   Sources/*.swift "$out/reader.o" "$out/zstd.o" -o "$app/Contents/MacOS/TokenBar"
cp Resources/Info.plist "$app/Contents/"
cp Vendor/zstd/LICENSE "$app/Contents/Resources/Zstandard-LICENSE.txt"
/usr/bin/swift Resources/Icon.swift "$out/AppIcon.iconset"
/usr/bin/iconutil -c icns "$out/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
/usr/bin/codesign --force --sign - --identifier local.levinnki.TokenBar "$app"
/usr/bin/codesign --verify --strict "$app"
echo "$app"
