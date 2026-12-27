#!/bin/zsh
# Builds RGBSync.app. macOS ties permissions to the ad-hoc signature, so a rebuild may ask for them again.
set -e
cd "${0:A:h}"
app=build/RGBSync.app
rm -rf $app
mkdir -p $app/Contents/MacOS
swiftc -O -swift-version 5 Sources/*.swift -o $app/Contents/MacOS/RGBSync
cat > $app/Contents/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.rgbsync</string>
<key>CFBundleName</key><string>RGBSync</string>
<key>CFBundleExecutable</key><string>RGBSync</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign --force --sign - $app
echo "$PWD/$app"
