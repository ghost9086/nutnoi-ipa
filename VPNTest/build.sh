#!/bin/bash
set -euo pipefail

SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"
LWIP="$PWD/lwip"

rm -rf Payload
mkdir -p Payload/NutNoiVPN.app/PlugIns/PacketTunnel.appex

# Build lwIP static library (C sources vendored from zhuhaow/tun2socks, BSD-3).
echo "Building lwIP..."
rm -rf lwip-obj liblwip.a
mkdir -p lwip-obj
for f in $(find "$LWIP/src" -name "*.c"); do
  obj="lwip-obj/$(basename "$f" .c).o"
  clang -arch arm64 \
    -mios-version-min=15.0 \
    -isysroot "$SDK_PATH" \
    -O2 -w \
    -I"$LWIP/include" \
    -c "$f" -o "$obj"
done
ar rcs liblwip.a lwip-obj/*.o
echo "lwIP built."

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

# Packet tunnel extension (lwIP-based stack relay)
clang++ -arch arm64 \
  -mios-version-min=15.0 \
  -isysroot "$SDK_PATH" \
  -fobjc-arc \
  -O2 \
  -I"$LWIP/include" \
  -o Payload/NutNoiVPN.app/PlugIns/PacketTunnel.appex/PacketTunnel \
  PacketTunnelProvider.mm \
  StackRelay.mm \
  -Wl,-e,_NSExtensionMain \
  -L"$PWD" -llwip \
  -framework Foundation \
  -framework NetworkExtension

cp AppInfo.plist Payload/NutNoiVPN.app/Info.plist
cp ExtInfo.plist Payload/NutNoiVPN.app/PlugIns/PacketTunnel.appex/Info.plist

ldid -SAppEnt.plist Payload/NutNoiVPN.app/NutNoiVPN
ldid -SExtEnt.plist Payload/NutNoiVPN.app/PlugIns/PacketTunnel.appex/PacketTunnel

rm -f NutNoiVPN.tipa
ditto -c -k --keepParent Payload NutNoiVPN.tipa
ls -lh NutNoiVPN.tipa
