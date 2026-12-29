# keelView

A photo frame for the iPad (and iPhone) that shows the photos of one folder on your NAS.

Set up by scanning a code: the page of [keelNAS](https://github.com/keelos-dev/keelNAS) shows a code, keelView
scans it, and you accept the iPad on that page. For any other NAS, type in a shared folder (SMB). keelView only reads; nothing
on the NAS is changed, and nothing leaves your network.

It has two layers:

- **Browsing**: the folders and photos of the chosen folder. Tap a photo to see it full screen, swipe left and
  right for its neighbours.
- **Slideshow**: after a while without a touch (one minute unless you choose otherwise) the slideshow comes up
  over whatever you were looking at. The photos stand side by side, each as tall as the screen, and drift slowly
  from left to right, so there are no black bars; drag to look back or hurry ahead. (Or, in Settings, one whole
  photo at a time with a cross-fade, where a swipe turns the page.) Tap to leave: the browser is exactly where
  you left it.

The slideshow's order is made ahead of time, over all photos below the folder (random, or by name). That is why
swiping back shows the same photos again, and why every photo is shown once before any is shown twice. keelView
looks for new photos when it starts and every few minutes; new ones are mixed into what is still to come.

The screen stays on while keelView is in front. At night (23:00 to 7:00, or the hours set in Settings) it shows no photos: the
screen goes black and as dim as it can, and a tap brings keelView back.

## Setting up

**keelNAS**: scan the keelView code on the keelNAS page (Settings, "Scan a code from keelNAS"). The code only says
where the NAS is; the iPad then asks to be let in and shows a number, and on the keelNAS page you accept the device
with that number and choose the folder it may show. The iPad gets its own token for that one folder, which the
keelNAS page can take away again. How the two talk is in [docs/protocol.md](docs/protocol.md).

**Another NAS** (SMB), in Settings:

| | |
|---|---|
| Server | the NAS's name or address (`nas.local`, `192.168.1.10`, or `address:port`) |
| Share | the share's name |
| Folder | a folder inside the share; empty for the whole share |
| User, Password | an account that may read the share; empty user for guest access |

The token or password is kept in the device's Keychain.

## Building

Needs Xcode 16 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
xcodegen generate
open KeelView.xcodeproj
```

Set your own team and bundle identifier in `project.yml` to run on a device.

### Tests

The UI tests walk through browsing, the slideshow and swiping back, once paired by a code and once over SMB,
against two servers with numbered test photos on this Mac (a stand-in for keelNAS's photo service, and an SMB
server):

```sh
tools/test.sh "iPad (A16)"     # starts the servers, runs the tests in that simulator, stops the servers
```

`tools/testserver.sh` runs the servers alone. Debug builds take their settings from the environment
(`KV_PAIRCODE`, or `KV_HOST`, `KV_SHARE`, `KV_FOLDER`, `KV_USER`, `KV_PASS`; also `KV_IDLE`, `KV_SLIDE`,
`KV_SHUFFLE`), which is how the tests start the app without typing or a camera.

## How it is made

| File | |
|---|---|
| `KeelSource.swift`, `Pairing.swift`, `PairView.swift` | keelNAS's photo service; the pairing code and its scanner |
| `SMBSession.swift` | one SMB connection: list a folder, read a file |
| `Library.swift` | the folder's listings for browsing; the list of all photos (saved between runs) |
| `Playlist.swift` | the slideshow's order |
| `ImageStore.swift` | thumbnails (kept on disk) and screen-sized photos (a few in memory) |
| `AppModel.swift` | the two layers; the slideshow is a window of its own above the browser |
| `TouchSpy.swift` | notices every touch, to know when nobody has touched the screen for a while |
| `PhotoPager.swift` | one photo at a time with swiping; used by both layers |

Not there yet: videos and Live Photos (photos only), pinch to zoom.

## License

BSD 2-Clause, see [LICENSE](LICENSE).

SMB is spoken by [AMSMB2](https://github.com/amosavian/AMSMB2) and [libsmb2](https://github.com/sahlberg/libsmb2)
(LGPL 2.1).
