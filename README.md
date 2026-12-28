# keelView

A photo frame for the iPad (and iPhone) that shows the photos of one folder on your NAS.

keelView reads a shared folder over SMB: a share of [keelNAS](https://github.com/keelos-dev/keelNAS), or of any
other NAS. It only reads; nothing on the NAS is changed, and nothing leaves your network.

It has two layers:

- **Browsing**: the folders and photos of the chosen folder. Tap a photo to see it full screen, swipe left and
  right for its neighbours.
- **Slideshow**: after a while without a touch (one minute unless you choose otherwise) the slideshow comes up
  over whatever you were looking at. Swipe right to see the photos that were just shown again, swipe left to go
  ahead; it then carries on by itself. Tap to leave: the browser is exactly where you left it.

The slideshow's order is made ahead of time, over all photos below the folder (random, or by name). That is why
swiping back shows the same photos again, and why every photo is shown once before any is shown twice. keelView
looks for new photos when it starts and every few hours; new ones are mixed into what is still to come.

The screen stays on while keelView is in front.

## Setting up

Settings (the gear) asks for:

| | |
|---|---|
| Server | the NAS's name or address (`nas.local`, `192.168.1.10`, or `address:port`) |
| Share | the share's name |
| Folder | a folder inside the share; empty for the whole share |
| User, Password | an account that may read the share; empty user for guest access |

The password is kept in the device's Keychain.

## Building

Needs Xcode 16 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
xcodegen generate
open KeelView.xcodeproj
```

Set your own team and bundle identifier in `project.yml` to run on a device.

### Tests

The UI test walks through browsing, the slideshow and swiping back, against an SMB server with numbered test
photos on this Mac:

```sh
tools/testserver.sh        # leave running: 127.0.0.1:4450, share "photos", user test / test123
xcodebuild -project KeelView.xcodeproj -scheme KeelView \
  -destination 'platform=iOS Simulator,name=iPad (A16)' test
```

Debug builds take the same settings from the environment (`KV_HOST`, `KV_SHARE`, `KV_FOLDER`, `KV_USER`,
`KV_PASS`, `KV_IDLE`, `KV_SLIDE`, `KV_SHUFFLE`), which is how the test starts the app without typing.

## How it is made

| File | |
|---|---|
| `SMBSession.swift` | one SMB connection: list a folder, read a file |
| `Library.swift` | the folder's listings for browsing; the list of all photos (saved between runs) |
| `Playlist.swift` | the slideshow's order |
| `ImageStore.swift` | thumbnails (kept on disk) and screen-sized photos (a few in memory) |
| `AppModel.swift` | the two layers; the slideshow is a window of its own above the browser |
| `TouchSpy.swift` | notices every touch, to know when nobody has touched the screen for a while |
| `PhotoPager.swift` | one photo at a time with swiping; used by both layers |

Not there yet: videos and Live Photos (photos only), pinch to zoom, choosing the share and folder from a list.

## License

BSD 2-Clause, see [LICENSE](LICENSE).

SMB is spoken by [AMSMB2](https://github.com/amosavian/AMSMB2) and [libsmb2](https://github.com/sahlberg/libsmb2)
(LGPL 2.1).
