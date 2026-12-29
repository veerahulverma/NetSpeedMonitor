#!/bin/bash
# Builds NetSpeed Monitor for Mac (Apple silicon and Intel). Needs only Apple's command line tools.
#   ./build.sh          the app and the disk image, in mac/dist
#   ./build.sh app      only the app
set -euo pipefail
cd "$(dirname "$0")"
version=$(sed -nE 's/.*Version = "([0-9.]+)".*/\1/p' ../src/Program.cs | head -1)
app="dist/NetSpeed Monitor.app"
rm -rf build dist
mkdir -p build "$app/Contents/MacOS" "$app/Contents/Resources"

for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -module-name NetSpeedMonitor -target "$arch-apple-macos13.0" Sources/*.swift -o "build/$arch" 2> "build/$arch.log" &
  pids[${#pids[@]}]=$!
done
failed=0
for p in "${pids[@]}"; do wait "$p" || failed=1; done
grep -hE "error:|warning:" build/*.log | grep -v "was deprecated in macOS 10.15" | sort -u || true
[ $failed = 0 ] || exit 1
lipo -create build/arm64 build/x86_64 -output "$app/Contents/MacOS/NetSpeedMonitor"

mkdir build/icon.iconset
"$app/Contents/MacOS/NetSpeedMonitor" --icon build/icon.iconset
iconutil -c icns build/icon.iconset -o "$app/Contents/Resources/AppIcon.icns"
cp ../server/nsm-bond-server.py ../LICENSE "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>NetSpeed Monitor</string>
  <key>CFBundleIdentifier</key><string>net.irahul.netspeedmonitor</string>
  <key>CFBundleExecutable</key><string>NetSpeedMonitor</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>© 2026 Rahul Verma. MIT License.</string>
</dict></plist>
PLIST
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
[ "${1:-}" = app ] && exit 0

mkdir build/disk
cp -R "$app" build/disk/
ln -s /Applications build/disk/Applications
hdiutil create -quiet -volname "NetSpeed Monitor" -srcfolder build/disk -format UDZO dist/NetSpeedMonitor.dmg
ls -lh dist
