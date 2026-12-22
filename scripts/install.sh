#!/usr/bin/env bash
# Signs an IPA with the saved Apple ID session and installs it on the iPhone on the USB cable.
# Usage: scripts/install.sh [file.ipa]     First time, or when the session has ended:
#        scripts/install.sh login <Apple ID>   (asks for the password and the 6-digit code)
# Never revokes a certificate: other apps on the phone use the old one.
set -euo pipefail
tool="$HOME/Applications/Impactor-patched"
export XDG_CONFIG_HOME="$tool/config" ANISETTE_V3="${ANISETTE_V3:-https://new.ani.sidestore.io}" RUST_LOG="${RUST_LOG:-plumesign=info}"
if [ "${1:-}" = login ]; then exec "$tool/plumesign" account login -u "$2"; fi
ipa="$(realpath "${1:-$(dirname "$0")/../out/GNavi.ipa}")"
id="$(python3 - <<'P'
import plistlib, socket, struct, sys
s = socket.socket(socket.AF_UNIX); s.connect("/var/run/usbmuxd")
p = plistlib.dumps({"MessageType": "ListDevices", "ClientVersionString": "x", "ProgName": "x"})
s.sendall(struct.pack("<IIII", 16 + len(p), 1, 8, 1) + p)
n = struct.unpack("<I", s.recv(16, socket.MSG_WAITALL)[:4])[0] - 16
found = [d["DeviceID"] for d in plistlib.loads(s.recv(n, socket.MSG_WAITALL))["DeviceList"] if d["Properties"]["ConnectionType"] == "USB"]
if len(found) != 1: sys.exit("Cần đúng một iPhone cắm cáp, đang thấy %d" % len(found))
print(found[0])
P
)"
out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
"$tool/plumesign" sign -p "$ipa" --apple-id --register-and-install --udid "$id" -o "$out/signed.ipa" </dev/null
