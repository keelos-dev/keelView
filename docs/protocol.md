# The photo service keelView talks to

keelView reads photos in two ways:

- from **keelNAS's photo service**, described here: set up by scanning a code and accepting the device on the
  NAS's page, nothing to type;
- from any NAS over **SMB**, typed in by hand (server, share, folder, user, password).

The photo service is small, read-only, and reachable on the NAS's own LAN address over HTTPS. A stand-in that
implements all of it in about 170 lines is [tools/testserver.py](../tools/testserver.py); the UI tests run against it.

## 1. The pairing code

The NAS's page shows one QR code for keelView. Its text is one line of JSON:

```json
{"keelview-pair": 1, "name": "nas", "addresses": ["https://192.168.1.20:8443"],
 "spki": "5f0c…64 hex digits…"}
```

| Field | |
|---|---|
| `keelview-pair` | the version, `1`. keelView refuses a larger number with "update the app". |
| `name` | the NAS's name, for display. |
| `addresses` | where the service is, `https://address[:port]`, tried in this order. The NAS's own LAN addresses; no path. |
| `spki` | SHA-256 of the service certificate's SubjectPublicKeyInfo (DER), lowercase hex. keelView accepts this key and no other, whatever else the certificate says, so a self-signed certificate is fine. The same form keelMGR's pairing code uses. |

Nothing in the code is secret, and it does not change: it only says where the NAS is and how to recognise it.
It can stay on the page, be printed, or be photographed. Who gets in is decided in the next step, on the NAS.

## 2. Pairing

**The device asks.** `POST /view/v1/pair`, no authorization, `Content-Type: application/json`:

```json
{"name": "Living room iPad"}
```

`name` is the device's name, for the NAS's page. The answer:

```json
{"token": "…", "device": "vw-1a2b3c4d5e6f7a8b", "check": "4821"}
```

| Field | |
|---|---|
| `token` | this device's secret from now on. keelView keeps it in the Keychain and sends it as `Authorization: Bearer <token>` with every other request. Until the device is accepted it opens nothing. |
| `device` | the device's id on the NAS (what the NAS's page accepts and removes). |
| `check` | a short number that keelView shows on its screen and the NAS shows next to the waiting device, so the person accepts the device they are holding and not somebody else's. |

Anyone on the network can ask, so the service keeps few waiting devices (say five; more get `429 {"error": "busy"}`)
and forgets one that nobody accepted after some minutes.

**Someone accepts it on the NAS's page.** The page lists the waiting device with its name and number. Accepting
it includes choosing the folder it may show; turning it down forgets it.

**The device waits.** `GET /view/v1/pair` with the token, every two seconds:

| Answer | |
|---|---|
| `200 {"state": "waiting"}` | nobody has decided yet. |
| `200 {"state": "paired", "name": "photos/album"}` | accepted. `name` is what to call the folder on screen. From now on the requests of section 3 work. |
| `401 {"error": "removed"}` | turned down, or waited too long. keelView says so; scanning again asks again. |

A token stands for one device and one folder.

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
| 401 | `removed` | The token is not (or no longer) known: the device was removed on the NAS's page. keelView says so; the code has to be scanned again. It does not ask again by itself. |
| 404 | `not_found` | No such folder or file (or outside the paired folder). |
| 403 | `waiting` | The device has asked but was not accepted yet (anything but `/view/v1/pair`). |
| 429 | `busy` | Pairing only: too many devices are waiting to be accepted. |

## 5. keelNAS's service

What keelNAS (from release 4561f46, December 2026) does within the above; the full account is in its own
documentation. keelView was run against it: pairing, browsing and the slideshow.

- Off until someone turns it on on the NAS's page ("keelView" tab); port 8444; a self-signed certificate that
  stays the same across upgrades.
- The code names the NAS by its IP address. If the address changes, paired devices no longer find it and have
  to scan again, so give the NAS a fixed address.
- Waiting devices: five at most, two from one address, forgotten after five minutes.
- `thumb`: JPEG, PNG, GIF, WebP, TIFF and BMP in four sizes (400, 1280, 2048, 3000; a request gets the next one
  up); `415 unsupported` for HEIC/HEIF and for very large pictures; `400` without `size`.
- `file` gives photo files only and honours `Range`; `all` up to 300,000 photos.
- Further error words: `400 bad_request`, `415 unsupported`.

## 6. What the NAS's page needs

- The keelView code, always the same.
- Devices waiting to be accepted (name, number, when they asked), each with "accept" (and the folder to give it)
  and "turn down".
- The list of paired devices (name, folder, when paired, last seen) with "remove". Removing ends that device's
  access at once.

The service gives a paired device read access to one folder's photos and nothing else: no writing, no other
folders, no other kinds of files needed.
