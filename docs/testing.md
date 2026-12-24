# Testing

| What | How |
|---|---|
| Settings, syncing, albums, storage limit, streaming ahead, offline | `test/run.sh`, on a Mac against a fake server (`test/server.py`) |
| Compiles for the iPad | `./build.sh` |
| Screens on the real device | `./snapshot.sh IPAD_IP [settings\|storage\|albums\|mix]` |

GitHub Actions runs the first two on every push and pull request
(`.github/workflows/ios.yml`) and keeps the built app as a download.

Not covered by either: touch, the background job, and anything only iOS 9 does.
No hosted machine has an iOS 9 device, so try those on an iPad before a release.
One trap: iOS 9 crashes on `dictionary[key] = nil`, which newer systems accept.
