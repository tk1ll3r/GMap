#!/bin/sh
export HOME=/emu/home ANDROID_SDK_ROOT=/emu/sdk
# Left behind when the container was killed.
rm -rf /emu/vvd/band10.vvd/*.lock
adb start-server
exec /emu/sdk/emulator/linux-x86_64/emulator -vela -avd band10 -port 5554 -show-kernel \
  -network-user-mode-options hostfwd=tcp:127.0.0.1:10055-10.0.2.15:101 -no-window -no-audio -grpc 8554 -qemu -semihosting
