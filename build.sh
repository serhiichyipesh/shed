#!/bin/sh
# ./build.sh             builds, tests and installs to ~/Applications
# ./build.sh dmg         builds for Apple silicon and Intel, and writes dist/Shed.dmg and Shed.zip
# ./build.sh app <dir>   only builds <dir>/Shed.app
set -e
cd "$(dirname "$0")"
version=1.1.2
mode=${1:-install}
bin=$(mktemp -d)
trap 'rm -rf "$bin"' EXIT
archs=$(uname -m)
case $mode in
  install) out="$HOME/Applications" ;;
  dmg) out="$bin/disk"; archs="arm64 x86_64" ;;
  app) out=${2:?"Say where: ./build.sh app <dir>"} ;;
  *) echo "Unknown: $mode"; exit 1 ;;
esac
app="$out/Shed.app"

for arch in $archs; do
  xcrun swiftc -O -swift-version 5 -parse-as-library -target "$arch-apple-macos15" *.swift -o "$bin/Shed-$arch"
done
lipo -create "$bin"/Shed-* -output "$bin/Shed"
"$bin/Shed" --self-test

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
rm -rf "$app/Contents/Resources/Icons" "$app/Contents/Resources/Skill"
cp -R Icons Skill "$app/Contents/Resources/"
"$bin/Shed" --icon "$bin/icon.png"
mkdir "$bin/AppIcon.iconset"
for size in 16 32 128 256 512; do
  sips -z $size $size "$bin/icon.png" --out "$bin/AppIcon.iconset/icon_${size}x$size.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) "$bin/icon.png" --out "$bin/AppIcon.iconset/icon_${size}x$size@2x.png" >/dev/null
done
iconutil -c icns "$bin/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
rm -f "$app/Contents/MacOS/Shed"
cp "$bin/Shed" "$app/Contents/MacOS/"
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.serhiichyipesh.shed</string>
<key>CFBundleName</key><string>Shed</string>
<key>CFBundleExecutable</key><string>Shed</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M%S)</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
codesign --force --sign - "$app"

case $mode in
  install)
    # macOS keeps showing the old icon until the app folder itself looks changed.
    touch "$app"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app"
    echo "Installed: $app" ;;
  dmg)
    mkdir -p dist
    ditto -c -k --norsrc --noextattr --keepParent "$app" dist/Shed.zip # For Homebrew. Extra files would break the signature.
    ln -s /Applications "$out/Applications"
    hdiutil create -quiet -volname Shed -srcfolder "$out" -format UDZO -ov dist/Shed.dmg
    shasum -a 256 dist/Shed.dmg dist/Shed.zip ;;
esac
