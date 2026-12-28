set -eu
app=SimplePrint.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp SimplePrint.ppd "$app/Contents/Resources/"
swift Icon.swift
iconutil -c icns AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
for cpu in arm64 x86_64; do
  swiftc -swift-version 5 -O -target "$cpu-apple-macos14.0" main.swift -o "print-$cpu"
done
lipo -create print-arm64 print-x86_64 -output "$app/Contents/MacOS/SimplePrint"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
"$app/Contents/MacOS/SimplePrint" --test
ditto -c -k --keepParent "$app" SimplePrint.zip
shasum -a 256 SimplePrint.zip > SHA256SUMS
