# Testing

**Before every push: `test/all.sh`**, on a Mac. It runs everything below but the real
device, in parallel, and ends with "all passed" or what failed. `test/all.sh 21 34`
limits it to those Android versions.

| What | How |
|---|---|
| Settings, syncing, albums, storage limit, streaming ahead, offline | `test/run.sh`, on a Mac against a fake server (`test/server.py`) |
| The same for Android | `android/test/run.sh`, on any computer |
| Remote control, over the network | in both of these: `test/remote.py` sends the same requests to each app's own server |
| Home Assistant | in both too: `test/mqtt.py` plays the MQTT broker, also ones that misbehave |
| Compiles for the iPad | `./build.sh` |
| Screens look as before | `test/screens.sh`, in a simulator |
| Android: compiles | `android/build.sh` |
| Android: screens look as before, taps, swipes and the remote control work | `android/test/device.sh`, in an emulator |
| Android: comes back after a crash, a hang, a kill, a restart | `android/test/device.sh staying` |
| Screens on the real device | `./snapshot.sh IPAD_IP [settings\|storage\|albums\|mix]` |

GitHub Actions runs the same for pull requests and on `main`
(`.github/workflows/tests.yml`), not when only `*.md` files changed. A change to one app
runs only that app's tests; `.github/affects.sh` decides that by the files. GitHub keeps the built apps and the pictures as downloads. It has few Macs: a job that
waited 15 minutes for one is cancelled, which is not a failed test; run it again.

The Android versions are 5.0, 6, 7.1, 8.0, 10, 12, 14 and 16, listed in
`android/test/versions`. Each needs its emulator image once, 2 to 4 GB:
`sdkmanager "emulator" "system-images;android-21;default;arm64-v8a"`, with `x86_64` on
an Intel computer.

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
picture and a `.diff.png` with the changes in red (on GitHub: the *screens-ios*
download of the run).

**In a pull request** a changed picture is not a failure. If a second run makes the same
one, GitHub commits it to the branch and shows it in a comment, before and after (one that
is as before in either run is only a warning): look
at them before merging, and `git pull` before you go on. The tests of that commit wait
for an approval; pushing an empty one (`git commit --allow-empty`) starts them without.
On `main`, and in a pull request from a fork, changed pictures still fail the tests.

On your own computer: `test/screens.sh update`, look at the pictures, commit them.
If only GitHub's pictures differ, take the ones from its download. It needs Xcode
and takes about 3 minutes.

**Android:** start an emulator with `android/test/emulator.sh 21`, then
`android/test/device.sh`, or with `update` to accept the new pictures. Each Android
version has a folder of its own, `test/screenshots/android-21`, because they draw
text and switches differently. The script erases the app's settings, so it refuses
real devices.

## Not covered

**iOS:** touch, the background job, and anything only iOS 9 does.
No hosted machine has an iOS 9 device, so try those on an iPad before a release.
One trap: iOS 9 crashes on `dictionary[key] = nil`, which newer systems accept.

**Android:** what makers change, such as battery savers that end apps, and versions
other than those above.
