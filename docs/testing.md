# Testing

| What | How |
|---|---|
| Settings, syncing, albums, storage limit, streaming ahead, offline | `test/run.sh`, on a Mac against a fake server (`test/server.py`) |
| Compiles for the iPad | `./build.sh` |
| Screens look as before | `test/screens.sh`, in a simulator |
| Screens on the real device | `./snapshot.sh IPAD_IP [settings\|storage\|albums\|mix]` |

GitHub Actions runs the first three on every push and pull request
(`.github/workflows/ios.yml`) and keeps the built app and the pictures as
downloads.

## The fake server

Neither test needs Immich, a real server or real photos. `test/server.py`, plain
Python, plays the immich-slideshow-old-devices server on the same machine: the
photo list, the photos and the errors. The simulator shares the Mac's network, so
the app in it reaches the server at `127.0.0.1`, on GitHub's machines too.

- The photos are gradients drawn on request, in the size the app asks for, some
  with the black borders the real server adds. They are always the same, so
  pictures of the screen can be compared.
- The tests steer it with `/set?...`: `down=1` makes it fail, for *Server
  offline*; others cut a photo short or change the number of photos.
- It imitates that server as of December 2026. If the real one changes its
  addresses or answers, the tests do not notice.

## Screenshots

`test/screens.sh` runs the app in an iOS 18 simulator with made-up photos, takes
a picture of every screen and compares it with `test/screenshots/ios/`. When
more than 8 pixels of a picture changed it fails, and `build/screens/` has the new
picture and a `.diff.png` with the changes in red (on GitHub: the *screens*
download of the run).

Changed on purpose? `test/screens.sh update`, look at the pictures, commit them.
If only GitHub's pictures differ, take the ones from its download. It needs Xcode
and takes about 3 minutes.

Pictures of another system go in a folder next to `ios`, from the same fake
server (`test/server.py`; `/set?pictures=1` gives it photos).

## Not covered

What no part of this covers: touch, the background job, and anything only iOS 9 does.
No hosted machine has an iOS 9 device, so try those on an iPad before a release.
One trap: iOS 9 crashes on `dictionary[key] = nil`, which newer systems accept.
