#!/bin/zsh
# Builds Brimly.app next to this script.
set -e
cd "$(dirname "$0")"
APP=Brimly.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 -target arm64-apple-macos14.2 \
  -framework SwiftUI -framework AppKit -framework IOKit -framework ServiceManagement -framework AVFoundation \
  -framework CoreAudio -framework AudioToolbox -framework CoreMediaIO -framework Network \
  -framework CoreWLAN -framework CoreLocation -framework IOBluetooth -framework EventKit -framework Vision -framework WebKit -framework Speech \
  Sources/*.swift -o "$APP/Contents/MacOS/Brimly"
swiftc -O -swift-version 5 -target arm64-apple-macos14.2 Helper/notch-hook.swift -o "$APP/Contents/MacOS/notch-hook"
# App icon (Icon/make-icon.swift draws it; remake it if the .icns is missing).
if [[ ! -f Icon/AppIcon.icns ]]; then
  swift Icon/make-icon.swift Icon/AppIcon.iconset && iconutil -c icns Icon/AppIcon.iconset -o Icon/AppIcon.icns && rm -rf Icon/AppIcon.iconset
fi
cp Icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Brimly</string>
  <key>CFBundleDisplayName</key><string>Brimly</string>
  <key>CFBundleIdentifier</key><string>com.joeski.notch</string>
  <key>CFBundleExecutable</key><string>Brimly</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.1</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>14.2</string>
  <key>LSUIElement</key><true/>
  <key>NSCameraUsageDescription</key><string>Brimly uses the camera for the Mirror.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Brimly shows your next meeting with a join button.</string>
  <key>NSRemindersFullAccessUsageDescription</key><string>Brimly shows reminders when they're due.</string>
  <key>NSBluetoothAlwaysUsageDescription</key><string>Brimly shows when headphones and other Bluetooth devices connect.</string>
  <key>NSLocationUsageDescription</key><string>macOS only shares the Wi-Fi network name with apps that have Location access.</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>macOS only shares the Wi-Fi network name with apps that have Location access.</string>
  <key>NSDesktopFolderUsageDescription</key><string>Brimly shows new screenshots saved to your Desktop.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>Brimly shows when a download finishes.</string>
  <key>NSAudioCaptureUsageDescription</key><string>Brimly controls each app's volume, speaker and EQ by passing its sound through Brimly.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>Live captions turn what your Mac is playing into subtitles, on this Mac.</string>
  <key>NSMicrophoneUsageDescription</key><string>NotchBrowse lets websites use your microphone when you allow it.</string>
  <key>NSLocalNetworkUsageDescription</key><string>Notch to Notch finds other Macs running Brimly on your Wi-Fi for a group chat.</string>
  <key>NSBonjourServices</key><array><string>_notchapp._tcp</string></array>
  <key>NSAppleEventsUsageDescription</key><string>Brimly shows and controls what's playing in Music and Spotify.</string>
</dict>
</plist>
PLIST
codesign --force --deep --sign - --identifier com.joeski.notch -r='designated => identifier "com.joeski.notch"' "$APP"
echo "Built $(pwd)/$APP"
