#!/bin/zsh
set -eu
cd -- "${0:A:h}"
out="$PWD/.build"
app="$out/TokenBar.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
export MACOSX_DEPLOYMENT_TARGET=13.0
/usr/bin/clang -O2 -IVendor/zstd -c Sources/LogReader.c -o "$out/reader.o"
/usr/bin/clang -O2 -c Vendor/zstd/zstddeclib.c -o "$out/zstd.o"
/usr/bin/swiftc -parse-as-library -target "$(uname -m)-apple-macosx13.0" -O -whole-module-optimization -import-objc-header Sources/LogReader.h \
   Sources/*.swift Vendor/Txray/*.swift -Xlinker "$out/reader.o" -Xlinker "$out/zstd.o" -o "$app/Contents/MacOS/TokenBar"
cp Resources/Info.plist "$app/Contents/"
cp Vendor/zstd/LICENSE "$app/Contents/Resources/Zstandard-LICENSE.txt"
cp Vendor/Txray/LICENSE "$app/Contents/Resources/Txray-LICENSE.txt"
cp Vendor/LobeIcons/LICENSE "$app/Contents/Resources/LobeIcons-LICENSE.txt"
/usr/bin/swift Resources/Icon.swift "$out/AppIcon.iconset"
/usr/bin/iconutil -c icns "$out/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
/usr/bin/codesign --force --sign - --identifier local.levinnki.TokenBar "$app"
/usr/bin/codesign --verify --strict "$app"
echo "$app"
