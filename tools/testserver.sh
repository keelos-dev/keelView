#!/bin/sh
# Two servers with the same numbered test photos, for the simulator and the UI tests:
#   - a stand-in for keelNAS's photo service on https://127.0.0.1:4460 (tools/testserver.py);
#     its pairing code is written to build/testserver/paircode.json; a device that asks is accepted
#     after 3 seconds (ACCEPT_AFTER=seconds|never|refuse)
#   - an SMB server on 127.0.0.1:4450 (share "photos", user test / test123)
# Needs python3 and openssl; everything goes under build/testserver. Runs until stopped.
set -e
cd "$(dirname "$0")/.."
D=build/testserver
mkdir -p "$D"
[ -x "$D/venv/bin/smbserver.py" ] || { python3 -m venv "$D/venv"; "$D/venv/bin/pip" -q install impacket pillow; }
if [ ! -d "$D/share/album" ]; then
    "$D/venv/bin/python" tools/testphotos.py "$D/share/album"
    # One HEIC among them, where this machine can make one.
    if command -v sips >/dev/null; then
        sips -s format heic "$D/share/album/IMG_0002.jpg" --out "$D/share/album/IMG_0002.heic" >/dev/null &&
            rm "$D/share/album/IMG_0002.jpg"
    fi
fi
if [ ! -f "$D/cert.pem" ]; then
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 \
        -keyout "$D/key.pem" -out "$D/cert.pem" -subj /CN=keelview-test -addext subjectAltName=IP:127.0.0.1 2>/dev/null
fi
SPKI=$(openssl x509 -in "$D/cert.pem" -pubkey -noout | openssl pkey -pubin -outform der | openssl dgst -sha256 -r | cut -d' ' -f1)
# The first address answers nothing: the app has to go on to the second.
printf '{"keelview-pair":1,"name":"test","addresses":["https://127.0.0.1:9","https://127.0.0.1:4460"],"spki":"%s"}\n' "$SPKI" > "$D/paircode.json"

"$D/venv/bin/python" tools/testserver.py "$D/share/album" "$D/cert.pem" "$D/key.pem" 4460 &
HTTPS=$!
"$D/venv/bin/smbserver.py" -smb2support -username test -password test123 -ip 127.0.0.1 -port 4450 photos "$PWD/$D/share" >/dev/null 2>&1 &
SMB=$!
trap 'kill $HTTPS $SMB 2>/dev/null' EXIT INT TERM
wait
