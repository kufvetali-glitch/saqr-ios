#!/bin/bash
# Fetches Python for iOS and builds the small part of FFmpeg that Saqr needs. Runs on a Mac, once; the result stays in Vendor/.
set -e
cd "$(dirname "$0")/.."; ROOT=$PWD; mkdir -p Vendor /tmp/saqr-src; cd /tmp/saqr-src
FF=n8.1.4
get() { [ -f "$2" ] || curl -sfL --retry 3 -o "$2" "$1"; [ -z "$3" ] || echo "$3  $2" | shasum -a 256 -c; }
get https://github.com/beeware/Python-Apple-support/releases/download/3.13-b20/Python-3.13-iOS-support.b20.tar.gz py.tgz 817b564fc4cc89be39ae1b165c8e1840efcbbfa3dfdd4e66dc2937319ce229a5
mkdir -p py && tar xzf py.tgz -C py && rm -rf "$ROOT/Vendor/Python.xcframework" && cp -R py/Python.xcframework "$ROOT/Vendor/"
get https://codeload.github.com/FFmpeg/FFmpeg/tar.gz/refs/tags/$FF ff.tgz
get https://downloads.sourceforge.net/project/lame/lame/3.100/lame-3.100.tar.gz lame.tgz ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e
source "$ROOT/Tools/ffmpeg-parts.sh"
for sdk in iphoneos iphonesimulator; do
  out="$ROOT/Vendor/ffmpeg/$sdk"; sys=$(xcrun -sdk $sdk --show-sdk-path); cc=$(xcrun -sdk $sdk -f clang)
  [ $sdk = iphoneos ] && T=arm64-apple-ios16.0 || T=arm64-apple-ios16.0-simulator
  f="-target $T -isysroot $sys -O2"
  rm -rf b-$sdk "$out" && mkdir -p b-$sdk/lame b-$sdk/ff && tar xzf lame.tgz -C b-$sdk/lame --strip 1 && tar xzf ff.tgz -C b-$sdk/ff --strip 1
  (cd b-$sdk/lame && ./configure -q --host=arm-apple-darwin --prefix="$out" --disable-shared --disable-frontend --disable-decoder CC="$cc" CFLAGS="$f -Wno-implicit-function-declaration" && make -s -j8 && make -s install)
  (cd b-$sdk/ff && ./configure --prefix="$out" --enable-cross-compile --target-os=darwin --arch=arm64 --cc="$cc" --extra-cflags="$f -I$out/include" --extra-ldflags="$f -L$out/lib" "${PARTS[@]}" && make -s -j8 && make -s install) > ff-$sdk.log 2>&1 || { tail -40 ff-$sdk.log; tail -30 b-$sdk/ff/ffbuild/config.log; exit 1; }
done
