# Photo Frame for old iPads

A native photo frame app for a jailbroken iPad 2 on iOS 9.3.5. It shows the
photos of one or more
[immich-slideshow-old-devices](https://github.com/damarte/immich-slideshow-old-devices)
servers, keeps them on the iPad, and comes back by itself after a crash, a hang
or a restart.

- Plays from the iPad's own storage, so it keeps going without Wi-Fi or a server
- Checks for new photos on a schedule and removes the ones you removed
- Any number of sources, added, changed and switched off on the iPad
- Slide time, crossfade, shuffle, and a black screen at night
- Portrait and landscape

Tested on one device: iPad 2 Wi-Fi (iPad2,1, A1395), iOS 9.3.5 (13G36).

**Contents:** [1. Jailbreak](#1-jailbreak) · [2. Make it permanent](#2-make-the-jailbreak-permanent) ·
[3. OpenSSH](#3-openssh) · [4. Build](#4-build) · [5. Install](#5-install) ·
[Using it](#using-it) · [How it works](#how-it-works) · [Troubleshooting](#troubleshooting)

## 1. Jailbreak

You do this at your own risk. Copy off anything you care about first, have the
Apple ID password at hand, and keep the iPad on power throughout.

There is no need to downgrade: iOS 9.3.5 can be jailbroken permanently. iOS 8.4.1
is worse here, as it lacks the ciphers (AES-GCM) many HTTPS servers now insist on.

1. On the iPad, close other apps and Safari tabs.
2. In Safari open `http://carbon.sep.lol` ([guide](https://ios.cfw.guide/using-carbon)) and tap **Run**.
3. Leave it alone. It ends with **Cydia** on the home screen.
   - It restarts, or the page reloads, without Cydia: run it again.
   - It sits on "Waiting for exploiting to finish" for minutes and nothing
     reacts: hold **Home + Power** until the Apple logo appears, then run it again.

If it never works, [EverPwnage](https://ios.cfw.guide/installing-everpwnage) is
an app that does the same and can install the next two steps too.

## 2. Make the jailbreak permanent

On 9.3.5 Carbon's jailbreak is gone after a restart until you add the
[iocaste](https://github.com/staturnzz/iocaste) untether.

1. Open Cydia and let it load its sources.
2. Search for **iocaste untether**, install it.
   **Do not leave Cydia or cut the power while it installs** (up to 5 minutes):
   an interrupted install can leave the iPad restarting for ever, and only a
   restore, which erases it, helps then.
3. Restart when asked. Then turn the iPad off and on once more: if Cydia still
   opens, the jailbreak is permanent.

## 3. OpenSSH

1. In Cydia, install **OpenSSH**.
2. Find the iPad's address in Settings > Wi-Fi > (i), and reserve it in your router.
3. On the Mac, put your key on the iPad. It asks for the root password, `alpine`
   unless you changed it:

   ```bash
   ./setup-ssh.sh IPAD_IP
   ```

4. **Change both default passwords.** Everyone knows `alpine`.

   ```bash
   ssh -oHostKeyAlgorithms=+ssh-rsa -oPubkeyAcceptedAlgorithms=+ssh-rsa root@IPAD_IP
   ```

   Then on the iPad: `passwd`, and `passwd mobile`.

The two `ssh-rsa` options are needed because the iPad's OpenSSH 6.7 is older than
what a current Mac accepts by default. A different key: `KEY=~/.ssh/other ./install.sh ...`

### HTTPS with Let's Encrypt

iOS 9 does not know Let's Encrypt's root. Open
<https://letsencrypt.org/certs/isrgrootx1.der> in Safari on the iPad and install
the profile once. The server must offer TLS 1.2. Plain `http://` works as well.

## 4. Build

On a Mac with Apple's Command Line Tools (`xcode-select --install`). No Xcode, no
iOS SDK, no Theos:

```bash
./build.sh
```

Test the syncing and settings code on the Mac, against a fake server:

```bash
test/run.sh
```

## 5. Install

Optional: copy `sources.example.json` to `sources.local.json` and put your
servers in. It is used only when the iPad has no settings yet, and git ignores it.

```bash
./install.sh IPAD_IP
```

Run `./build.sh` and this again to update; settings and photos stay. To take
everything off, photos and settings included:

```bash
./install.sh IPAD_IP remove
```

## Using it

- **Tap** for Previous, Pause, Next and Settings. **Swipe** to go back and forth.
- **Settings > Photo sources**: tap one to change or delete it, or add another.
  An address is what you would open in Safari, with options such as `?album_id=...`.
- **Settings > Dark at night** blacks the screen and turns the backlight to its
  lowest. A tap wakes it for two minutes.
- **Home** leaves the app; it returns after 5 minutes. For longer, use
  *Stay away for 30 minutes* in Settings first.

## How it works

| | |
|---|---|
| `src/Store.m` | settings, cache, syncing |
| `src/main.m`, `src/Settings.m` | slideshow, settings screen |
| `src/keeper.c` | `immichframe-keeper`, a root LaunchDaemon that keeps the app on screen |
| `src/UIKitMini.h`, `stubs/` | the little of UIKit used here, and link stubs |
| `pkg/` | Info.plist, icon, the daemon's plist and entitlements |

**Syncing.** The photo list comes from the server's `manifest.php`, or on older
versions from the page itself; photos from `proxy.php`, cut to this screen.
A server that fails to read one album answers with a shorter list, not an error,
so a photo is deleted only after 3 checks in a row without it, or 24 when more
than half would go.

**Staying up.** The app writes a heartbeat from its main thread every 5 seconds.
The keeper opens the app when it is not running, kills and reopens it after 60
seconds without a beat, and brings it back 5 minutes after Home.

**Building without an iOS SDK.** Apple's compiler still emits armv7, but no
current SDK has it. Foundation's headers come from the macOS SDK, the needed
parts of UIKit are declared by hand, and symbols are looked up when the app
starts. `ldid` on the iPad signs it. The approach comes from
[Project Cascadia](https://github.com/rzxvx/Project-Cascadia)'s boot app.

On the iPad:

    /Applications/ImmichFrame.app
    /usr/libexec/immichframe-keeper
    /Library/LaunchDaemons/org.immichframe.keeper.plist
    /var/log/immichframe-keeper.log           restarts and why
    /var/mobile/Library/ImmichFrame/          config.json, state.json, app.log, cache/

## Troubleshooting

- **See the screen from the Mac:** `./snapshot.sh IPAD_IP`, or with `settings` after it.
- **Install fails right after a restart:** give the iPad a minute, run it again.
- **"certificate" or "secure connection" errors under a source:** see [HTTPS](#https-with-lets-encrypt).
- **"no photo list there":** the address opens something else, such as a login page.
- **The iPad restarts for ever:** restore it with
  [Legacy iOS Kit](https://github.com/LukeZGD/Legacy-iOS-Kit/wiki/Restore-32-bit-Device).
  This erases it; start again at step 1.
