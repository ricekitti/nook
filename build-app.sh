#!/bin/zsh
set -e
cd "$(dirname "$0")"
swift build -c release
APP=build/Nook.app
rm -rf $APP; mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
cp .build/release/Nook $APP/Contents/MacOS/Nook
[ -f Resources/AppIcon.icns ] || swift tools/make-icon.swift "$PWD"
cp Resources/AppIcon.icns $APP/Contents/Resources/AppIcon.icns
cat > $APP/Contents/Info.plist <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Nook</string>
<key>CFBundleDisplayName</key><string>Nook</string>
<key>CFBundleIdentifier</key><string>local.nook.island</string>
<key>CFBundleExecutable</key><string>Nook</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIconName</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSAudioCaptureUsageDescription</key><string>Nook listens to your music app to animate the live waveform.</string>
<key>NSFocusStatusUsageDescription</key><string>Nook shows when a Focus turns on or off.</string>
<key>NSCalendarsFullAccessUsageDescription</key><string>Nook shows your upcoming events in the notch.</string>
<key>NSCalendarsUsageDescription</key><string>Nook shows your upcoming events in the notch.</string>
<key>NSBluetoothAlwaysUsageDescription</key><string>Nook shows when your AirPods and other Bluetooth devices connect or disconnect.</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppleEventsUsageDescription</key><string>Nook reads what Spotify or Music is playing and controls playback from the island.</string>
</dict></plist>
PL
codesign --force --sign - -r='designated => identifier "local.nook.island"' $APP
if [ "$1" = "--install" ]; then
  rm -rf /Applications/Nook.app && cp -R $APP /Applications/Nook.app && echo "installed /Applications/Nook.app"
fi
echo "built $APP"
