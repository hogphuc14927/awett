#!/bin/sh
# Tạo tệp cài đặt IPA chưa ký: build/AweTikTok.ipa (cần macOS + Xcode 26+ + xcodegen)
set -e
cd "$(dirname "$0")/.."
xcodegen generate -q
xcodebuild -project Awe.xcodeproj -scheme Awe -configuration Release -destination "generic/platform=iOS" \
  -derivedDataPath build/derived CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO -quiet build
rm -rf build/Payload build/AweTikTok.ipa
mkdir -p build/Payload
cp -R build/derived/Build/Products/Release-iphoneos/Awe.app build/Payload/
(cd build && zip -qry AweTikTok.ipa Payload && rm -rf Payload)
echo "build/AweTikTok.ipa"
