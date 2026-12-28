#!/bin/sh
# An SMB server with numbered test photos on 127.0.0.1:4450 (share "photos", user test / test123),
# for the simulator and the UI tests. Needs python3; everything goes under build/testserver.
set -e
cd "$(dirname "$0")/.."
D=build/testserver
mkdir -p "$D"
[ -x "$D/venv/bin/smbserver.py" ] || { python3 -m venv "$D/venv"; "$D/venv/bin/pip" -q install impacket pillow; }
[ -d "$D/share/album" ] || "$D/venv/bin/python" tools/testphotos.py "$D/share/album"
exec "$D/venv/bin/smbserver.py" -smb2support -username test -password test123 -ip 127.0.0.1 -port 4450 photos "$PWD/$D/share"
