set -eu
app=SimplePrint.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp Drivers.json LICENSE SimplePrint.ppd "$app/Contents/Resources/"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${GITHUB_RUN_NUMBER:-2}" "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION:-0.5.0}" "$app/Contents/Info.plist"
swift Icon.swift
iconutil -c icns AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
helper="$app/Contents/Helpers/SimpleScan.app"
scan="$helper/Contents"
mkdir -p "$scan/MacOS" "$scan/Resources"
cp Scan.plist "$scan/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${GITHUB_RUN_NUMBER:-2}" "$scan/Info.plist"
cp LICENSE "$scan/Resources/"
swift Icon.swift --scan
iconutil -c icns AppIcon.iconset -o "$scan/Resources/AppIcon.icns"
if cmp -s "$scan/Resources/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"; then exit 1; fi
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION:-0.5.0}" "$scan/Info.plist"
for cpu in arm64 x86_64; do
  swiftc -import-objc-header Printing.h -lcups -parse-as-library -swift-version 5 -target "$cpu-apple-macos14.0" SimpleScan.swift ReviewDesk.swift CropView.swift ScanDesk.swift ScannerList.swift Platen.swift VendorScan.swift NetworkPanel.swift ScanTransport.swift Surfaces.swift PrinterQueues.swift -o "scan-$cpu"
done
lipo -create scan-arm64 scan-x86_64 -output "$scan/MacOS/SimpleScan"
bash scanner-build.sh > scanner-build.log 2>&1 || { tail -100 scanner-build.log; exit 1; }
tail -16 scanner-build.log
mkdir -p "$scan/Helpers"
cp scanimage "$scan/Helpers/"
cp -R ScannerLicenses "$scan/Resources/"
codesign --force --sign - "$helper"
codesign --verify --strict "$helper"
"$scan/MacOS/SimpleScan" --test

for cpu in arm64 x86_64; do
  clang -target "$cpu-apple-macos14.0" -O2 -c Receiver.c -o "receiver-$cpu.o"
  swiftc -import-objc-header Receiver.h "receiver-$cpu.o" -lcups -swift-version 5 -O -target "$cpu-apple-macos14.0" main.swift ScanHelper.swift Presets.swift Updater.swift QueuePanel.swift Connections.swift Drivers.swift VendorInstaller.swift DeviceOptions.swift Settings.swift CustomDrivers.swift PrinterWizard.swift PrinterManager.swift PrinterDetails.swift PrintEngine.swift PrintDialog.swift Surfaces.swift PrinterQueues.swift -o "print-$cpu"
done
lipo -create print-arm64 print-x86_64 -output "$app/Contents/MacOS/SimplePrint"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
"$app/Contents/MacOS/SimplePrint" --test
if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
  "$app/Contents/MacOS/SimplePrint" --preview-test
fi
ditto -c -k --keepParent "$app" SimplePrint.zip
"$app/Contents/MacOS/SimplePrint" --verify-update SimplePrint.zip
probe=$(mktemp -d)
trap 'rm -rf "$probe"' EXIT
ditto "$helper" "$probe/SimpleScan.app"
open -W -n --stdout "$probe/output" "$probe/SimpleScan.app" --args --test
grep -F 'SimpleScan PDF test passed' "$probe/output"
open -W -n --stdout "$probe/window" "$probe/SimpleScan.app" --args --window-test
grep -F 'SimpleScan regular window passed' "$probe/window"
shasum -a 256 SimplePrint.zip ScannerSources.zip > SHA256SUMS

