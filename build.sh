set -eu
app=SimplePrint.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp Drivers.json LICENSE SimplePrint.ppd "$app/Contents/Resources/"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${GITHUB_RUN_NUMBER:-2}" "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION:-0.3.0}" "$app/Contents/Info.plist"
swift Icon.swift
iconutil -c icns AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
for cpu in arm64 x86_64; do
  swiftc -import-objc-header Printing.h -lcups -swift-version 5 -O -target "$cpu-apple-macos14.0" main.swift Presets.swift Updater.swift QueuePanel.swift Connections.swift Drivers.swift VendorInstaller.swift DeviceOptions.swift Settings.swift PrinterWizard.swift PrinterManager.swift PrintEngine.swift PrintDialog.swift -o "print-$cpu"
done
lipo -create print-arm64 print-x86_64 -output "$app/Contents/MacOS/SimplePrint"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
"$app/Contents/MacOS/SimplePrint" --test
ditto -c -k --keepParent "$app" SimplePrint.zip
"$app/Contents/MacOS/SimplePrint" --verify-update SimplePrint.zip
shasum -a 256 SimplePrint.zip > SHA256SUMS
