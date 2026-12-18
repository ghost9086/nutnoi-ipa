#!/bin/bash
set -euo pipefail

SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"

rm -rf Payload
mkdir -p Payload/NutNoi.app

clang -arch arm64 \
  -mios-version-min=15.0 \
  -isysroot "$SDK_PATH" \
  -fobjc-arc \
  -O2 \
  -o Payload/NutNoi.app/NutNoi \
  main.m \
  -framework UIKit \
  -framework Foundation \
  -framework CoreGraphics

cp Info.plist Payload/NutNoi.app/Info.plist

# Ad-hoc signing so TrollStore can install the IPA.
codesign --force --deep --sign - Payload/NutNoi.app

rm -f NutNoi.ipa
ditto -c -k --keepParent Payload NutNoi.ipa

ls -lh NutNoi.ipa
