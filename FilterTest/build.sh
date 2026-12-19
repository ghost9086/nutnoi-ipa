#!/bin/bash
set -euo pipefail

SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"

rm -rf Payload
mkdir -p Payload/NutNoiFilter.app/PlugIns/FilterProvider.appex

clang -arch arm64 \
  -mios-version-min=15.0 \
  -isysroot "$SDK_PATH" \
  -fobjc-arc \
  -O2 \
  -o Payload/NutNoiFilter.app/NutNoiFilter \
  main.m \
  -framework UIKit \
  -framework Foundation \
  -framework NetworkExtension

clang++ -arch arm64 \
  -mios-version-min=15.0 \
  -isysroot "$SDK_PATH" \
  -fobjc-arc \
  -O2 \
  -o Payload/NutNoiFilter.app/PlugIns/FilterProvider.appex/FilterProvider \
  FilterProvider.mm \
  -Wl,-e,_NSExtensionMain \
  -framework Foundation \
  -framework NetworkExtension

cp AppInfo.plist Payload/NutNoiFilter.app/Info.plist
cp ExtInfo.plist Payload/NutNoiFilter.app/PlugIns/FilterProvider.appex/Info.plist

ldid -SAppEnt.plist Payload/NutNoiFilter.app/NutNoiFilter
ldid -SExtEnt.plist Payload/NutNoiFilter.app/PlugIns/FilterProvider.appex/FilterProvider

rm -f NutNoiFilter.tipa
ditto -c -k --keepParent Payload NutNoiFilter.tipa
ls -lh NutNoiFilter.tipa
