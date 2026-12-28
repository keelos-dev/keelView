"""A stand-in for keelNAS's photo service (docs/protocol.md), for the simulator and the UI tests.

    testserver.py DIR CERT KEY [PORT]

Serves the photos below DIR on https://127.0.0.1:PORT. The pairing code "testcode" always works
(a real service takes a code once); every pairing gets its own token. Needs Pillow for /thumb.
"""
import io, json, os, secrets, ssl, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

from PIL import Image, ImageOps

ROOT = os.path.realpath(sys.argv[1])
PHOTO = {'.jpg', '.jpeg', '.heic', '.heif', '.png', '.gif', '.webp', '.tif', '.tiff', '.bmp'}
tokens = {}  # token -> device id


def inside(rel):
    """The real path of rel below ROOT, or None when it is not below it."""
    full = os.path.realpath(os.path.join(ROOT, rel))
    return full if full == ROOT or full.startswith(ROOT + os.sep) else None


class Handler(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, *args):
        pass

    def answer(self, status, body, kind='application/json'):
        if isinstance(body, (dict, list)):
            body = json.dumps(body, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header('Content-Type', kind)
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        length = int(self.headers.get('Content-Length') or 0)
        try:
            body = json.loads(self.rfile.read(length) or b'{}')
        except ValueError:
            return self.answer(400, {'error': 'bad_request'})
        if urlparse(self.path).path != '/view/v1/pair':
            return self.answer(404, {'error': 'not_found'})
        if body.get('code') != 'testcode':
            return self.answer(400, {'error': 'bad_code'})
        token, device = secrets.token_urlsafe(32), 'vw-' + secrets.token_hex(8)
        tokens[token] = device
        self.answer(200, {'token': token, 'device': device, 'name': os.path.basename(ROOT)})

    def do_GET(self):
        url = urlparse(self.path)
        query = {k: v[0] for k, v in parse_qs(url.query).items()}
        auth = self.headers.get('Authorization', '')
        if not auth.startswith('Bearer ') or auth[7:] not in tokens:
            return self.answer(401, {'error': 'removed'})
        what = url.path.removeprefix('/view/v1/')
        full = inside(query.get('path', ''))
        if full is None:
            return self.answer(404, {'error': 'not_found'})

        if what == 'list':
            if not os.path.isdir(full):
                return self.answer(404, {'error': 'not_found'})
            dirs, photos = [], []
            for e in os.scandir(full):
                if e.name.startswith('.'):
                    continue
                if e.is_dir():
                    dirs.append(e.name)
                elif os.path.splitext(e.name)[1].lower() in PHOTO:
                    st = e.stat()
                    photos.append({'name': e.name, 'size': st.st_size, 'mtime': int(st.st_mtime)})
            return self.answer(200, {'dirs': sorted(dirs), 'photos': sorted(photos, key=lambda p: p['name'])})

        if what == 'all':
            photos = []
            for base, dirs, files in os.walk(ROOT):
                dirs[:] = [d for d in dirs if not d.startswith('.')]
                for name in files:
                    if not name.startswith('.') and os.path.splitext(name)[1].lower() in PHOTO:
                        st = os.stat(os.path.join(base, name))
                        rel = os.path.relpath(os.path.join(base, name), ROOT).replace(os.sep, '/')
                        photos.append({'path': rel, 'size': st.st_size, 'mtime': int(st.st_mtime)})
            return self.answer(200, {'photos': photos})

        if not os.path.isfile(full):
            return self.answer(404, {'error': 'not_found'})
        if what == 'file':
            with open(full, 'rb') as f:
                return self.answer(200, f.read(), 'application/octet-stream')
        if what == 'thumb':
            try:
                size = max(64, min(4096, int(query.get('size', '400'))))
                im = ImageOps.exif_transpose(Image.open(full))
                im.thumbnail((size, size))
                out = io.BytesIO()
                im.convert('RGB').save(out, 'JPEG', quality=85)
            except Exception:
                return self.answer(415, {'error': 'no_thumb'})  # e.g. HEIC: the app reads the file itself
            return self.answer(200, out.getvalue(), 'image/jpeg')
        self.answer(404, {'error': 'not_found'})


port = int(sys.argv[4]) if len(sys.argv) > 4 else 4460
server = ThreadingHTTPServer(('127.0.0.1', port), Handler)
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain(sys.argv[2], sys.argv[3])
server.socket = ctx.wrap_socket(server.socket, server_side=True)
print(f'photo service on https://127.0.0.1:{port}', flush=True)
server.serve_forever()
