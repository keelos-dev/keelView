# The photo service keelView talks to

keelView reads photos in two ways:

- from **keelNAS's photo service**, described here: set up by scanning a pairing code, nothing to type;
- from any NAS over **SMB**, typed in by hand (server, share, folder, user, password).

The photo service is small, read-only, and reachable on the NAS's own LAN address over HTTPS. A stand-in that
implements all of it in about 150 lines is [tools/testserver.py](../tools/testserver.py); the UI tests run against it.

## 1. The pairing code

The NAS's page shows a QR code for one folder ("Pair keelView"). Its text is one line of JSON:

```json
{"keelview-pair": 1, "name": "nas", "addresses": ["https://192.168.1.20:8443"],
 "spki": "5f0c…64 hex digits…", "code": "k3n8…", "until": "2026-12-28T03:10:00Z"}
```

| Field | |
|---|---|
| `keelview-pair` | the version, `1`. keelView refuses a larger number with "update the app". |
| `name` | the NAS's name, for display. |
| `addresses` | where the service is, `https://address[:port]`, tried in this order. The NAS's own LAN addresses; no path. |
| `spki` | SHA-256 of the service certificate's SubjectPublicKeyInfo (DER), lowercase hex. keelView accepts this key and no other, whatever else the certificate says, so a self-signed certificate is fine. The same form keelMGR's pairing code uses. |
| `code` | the one-time pairing code: valid a few minutes, usable once. |
| `until` | when the code stops working, RFC 3339 UTC. Optional; keelView refuses a code that is past it without asking the NAS. |

The folder is not in the code: the NAS remembers which folder the code was made for.

## 2. Pairing

`POST /view/v1/pair`, no authorization, `Content-Type: application/json`:

```json
{"code": "k3n8…", "name": "Living room iPad"}
```

`name` is the device's name, for the NAS's list of paired devices. The answer:

```json
{"token": "…", "device": "vw-1a2b3c4d5e6f7a8b", "name": "photos/album"}
```

| Field | |
|---|---|
| `token` | this device's secret from now on. keelView keeps it in the Keychain and sends it as `Authorization: Bearer <token>` with every other request. It stands for one device and one folder. |
| `device` | the device's id on the NAS (what the NAS's page removes). |
| `name` | what to call the paired folder on screen. |

A code that is unknown, used or too old: `400 {"error": "bad_code"}`.

## 3. Reading

All `GET`, all with `Authorization: Bearer <token>`. Every `path` is relative to the paired folder, with `/`
between names, no leading `/`, percent-encoded as a query value; `""` is the paired folder itself. The service
must not let a path lead outside the paired folder (`..`, symbolic links).

| Request | Answer |
|---|---|
| `/view/v1/list?path=P` | One folder: `{"dirs": ["2025", "2026"], "photos": [{"name": "IMG_0001.jpg", "size": 2412345, "mtime": 1766900000}]}`. `dirs` are names of sub-folders, `photos` the image files directly in it; `mtime` in seconds since 1970. |
| `/view/v1/all` | Every photo below the paired folder, for the slideshow: `{"photos": [{"path": "2026/01/IMG_0001.jpg", "size": 2412345, "mtime": 1766900000}]}`. Optional: `501` and keelView walks the folders with `list`. |
| `/view/v1/file?path=P` | The file's bytes as they are. |
| `/view/v1/thumb?path=P&size=N` | The photo as a JPEG of at most about `N` pixels on its long side, turned upright (EXIF orientation applied). keelView asks for 400 (the grid) and for the screen's long side (viewing, up to 3000). The service may answer with the nearest size it keeps, and never needs to enlarge. Optional, see below. |

Which files count as photos: keelView shows `jpg jpeg heic heif png gif webp tif tiff bmp` and leaves out names
starting with `.`; it filters what it is given, so the service may list more. It also leaves out folders whose
names start with `.`, `@`, `#` or `$`.

`thumb` is what makes the grid quick (a 30 KB answer instead of a 3 MB original), but a service can start without it:

- `501`: this service makes no smaller versions. keelView stops asking and reads whole files.
- `415`: not of this file (a format the service cannot decode, such as HEIC). keelView reads that file whole and
  makes it smaller itself.

## 4. Errors

Anything but `200` carries `{"error": "<word>", "message": "<optional text for people>"}`.

| Status | `error` | |
|---|---|---|
| 401 | `removed` | The token is not (or no longer) known: the device was removed on the NAS's page. keelView says so and asks for a new code; it does not try again by itself. |
| 404 | `not_found` | No such folder or file (or outside the paired folder). |
| 400 | `bad_code` | Pairing only. |

## 5. What the NAS's page needs

- "Pair keelView" on a share or a folder: shows the code (and makes it useless after a few minutes or one use).
- The list of paired devices (name, folder, when paired, last seen) with "remove". Removing ends that device's
  access at once.

The service gives a paired device read access to one folder's photos and nothing else: no writing, no other
folders, no other kinds of files needed.
