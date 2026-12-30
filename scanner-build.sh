#!/bin/bash
set -euo pipefail
out="$PWD"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
curl --retry 2 -fsSL https://gitlab.com/-/project/429008/uploads/843c156420e211859e974f78f64c3ea3/sane-backends-1.4.0.tar.gz -o sane.tar.gz
curl --retry 2 -fsSL https://github.com/libjpeg-turbo/libjpeg-turbo/releases/download/3.2.2/libjpeg-turbo-3.2.2.tar.gz -o jpeg.tar.gz
echo 'f99205c903dfe2fb8990f0c531232c9a00ec9c2c66ac7cb0ce50b4af9f407a72  sane.tar.gz' | shasum -a 256 -c -
echo '6d47c2b56790451c118a7a5d6a905c7a0f0ca51ba7adeaf5321f576d95ed385a  jpeg.tar.gz' | shasum -a 256 -c -
zip -0q "$out/ScannerSources.zip" sane.tar.gz jpeg.tar.gz
mkdir jpeg
tar xzf jpeg.tar.gz -C jpeg --strip-components=1
export MACOSX_DEPLOYMENT_TARGET=14.0
for cpu in arm64 x86_64; do
  unset CFLAGS CXXFLAGS LDFLAGS CPPFLAGS PKG_CONFIG_LIBDIR PKG_CONFIG_PATH JPEG_LIBS JPEG_CFLAGS XML_LIBS XML_CFLAGS
  mkdir "$cpu"
  cd "$cpu"
  prefix="$PWD/prefix"
  cmake -S ../jpeg -B codec -DCMAKE_OSX_ARCHITECTURES="$cpu" -DCMAKE_INSTALL_PREFIX="$prefix" -DCMAKE_BUILD_TYPE=Release -DWITH_SIMD=OFF -DWITH_TURBOJPEG=OFF -DENABLE_SHARED=OFF -DENABLE_STATIC=ON
  cmake --build codec --target jpeg-static -j4
  mkdir -p "$prefix/lib" "$prefix/include"
  cp codec/libjpeg.a "$prefix/lib/"
  cp ../jpeg/src/{jerror,jmorecfg,jpeglib}.h codec/jconfig.h "$prefix/include/"
  tar xzf ../sane.tar.gz --strip-components=1
  export PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig" PKG_CONFIG_PATH=""
  export CFLAGS="-arch $cpu -O2 -Wno-error=implicit-function-declaration -Wno-error=incompatible-function-pointer-types -std=gnu11" CXXFLAGS="-arch $cpu -O2"
  export CPPFLAGS="-I$prefix/include -I$(xcrun --show-sdk-path)/usr/include/libxml2" LDFLAGS="-arch $cpu -L$prefix/lib"
  export XML_LIBS=-lxml2 XML_CFLAGS="-I$(xcrun --show-sdk-path)/usr/include/libxml2" JPEG_LIBS=-ljpeg JPEG_CFLAGS="-I$prefix/include"
  arch_args=""
  if [ "$cpu" = x86_64 ]; then arch_args="--build=aarch64-apple-darwin --host=x86_64-apple-darwin"; fi
  BACKENDS="epsonds epson2 pixma xerox_mfp test" ./configure $arch_args --prefix=/var/empty --disable-shared --enable-static --enable-preload --without-usb --without-gphoto2 --without-snmp --disable-saned --disable-dependency-tracking --without-usb-record-replay
  for part in include lib sanei backend; do make -C "$part" -j4; done
  make -C frontend -j4 scanimage
  cp frontend/scanimage "$work/scanimage-$cpu"
  otool -L frontend/scanimage
  if otool -L frontend/scanimage | grep -E '/opt/|/usr/local/|/private/'; then exit 1; fi
  for name in epson2 epsonds pixma xerox_mfp test; do grep -F "PRELOAD_DEFN($name)" backend/dll-preload.h; done
  cd ..
done
lipo -create scanimage-arm64 scanimage-x86_64 -output "$out/scanimage"
codesign --force --sign - "$out/scanimage"
mkdir conf
export SANE_CONFIG_DIR="$PWD/conf"
echo test > conf/dll.conf
"$out/scanimage" -d test:0 --format=tiff --resolution 75 --mode Color -x 20 -y 20 > sample.tiff
sips -g pixelWidth sample.tiff
mkdir -p "$out/ScannerLicenses"
cp arm64/{COPYING,LICENSE} jpeg/{LICENSE.md,README.ijg} "$out/ScannerLicenses/"
echo "Scanner backend test passed"
