#!/bin/bash
set -euo pipefail

SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"

rm -rf Payload
mkdir -p Payload/NutNoiVPN.app/PlugIns/PacketTunnel.appex

# Main app
clang -arch arm64 \
  -mios-version-min=15.0 \
  -isysroot "$SDK_PATH" \
  -fobjc-arc \
  -O2 \
  -o Payload/NutNoiVPN.app/NutNoiVPN \
  main.m \
  -framework UIKit \
  -framework Foundation \
  -framework NetworkExtension

# Packet tunnel extension (ObjC++ so use clang++ for libc++)
clang++ -arch arm64 \
  -mios-version-min=15.0 \
  -isysroot "$SDK_PATH" \
  -fobjc-arc \
  -O2 \
  -o Payload/NutNoiVPN.app/PlugIns/PacketTunnel.appex/PacketTunnel \
  PacketTunnelProvider.mm \
  -Wl,-e,_NSExtensionMain \
  -framework Foundation \
  -framework NetworkExtension

cp AppInfo.plist Payload/NutNoiVPN.app/Info.plist
cp ExtInfo.plist Payload/NutNoiVPN.app/PlugIns/PacketTunnel.appex/Info.plist

# Ad-hoc style signing with ldid so TrollStore keeps our entitlements.
ldid -SAppEnt.plist Payload/NutNoiVPN.app/NutNoiVPN
ldid -SExtEnt.plist Payload/NutNoiVPN.app/PlugIns/PacketTunnel.appex/PacketTunnel

rm -f NutNoiVPN.tipa
ditto -c -k --keepParent Payload NutNoiVPN.tipa
ls -lh NutNoiVPN.tipa AppInfo.plist ExtInfo.plist
