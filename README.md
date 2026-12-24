# Photo Frame for old iPads

A native photo frame app for a jailbroken iPad 2 on iOS 9.3.5. It shows the
photos of one or more
[immich-slideshow-old-devices](https://github.com/damarte/immich-slideshow-old-devices)
servers, keeps them on the iPad, and comes back by itself after a crash, a hang
or a restart.

- Plays from the iPad's own storage, so it keeps going without Wi-Fi or a server
- Checks for new photos on a schedule and removes the ones you removed
- Any number of sources, added, changed and switched off on the iPad
- Pin one album, show them all, or save mixes of several
- Slide time, crossfade, shuffle, and a black screen at night
- Portrait and landscape: photos for both are downloaded up front, so turning the
  iPad needs no server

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
2. In Safari open `http://carbon.sep.lol` ([guide](https://ios.cfw.guide/using-carbon)).
3. **Tap "Install certs" at the very top of that page first**, and install the
   profile it opens (Install, passcode if asked, Install again). iOS 9's own
   certificates are too old for many of today's HTTPS sites, Cydia's repositories
   among them. [What is in it](#certificates).
4. Go back to the page in Safari and tap **Run**.
5. Leave it alone. It ends with **Cydia** on the home screen.
   - It restarts, or the page reloads, without Cydia: run it again.
   - It sits on "Waiting for exploiting to finish" for minutes and nothing
     reacts: hold **Home + Power** until the Apple logo appears, then run it again.

If it never works, [EverPwnage](https://ios.cfw.guide/installing-everpwnage) is
an app that does the same and can install the next two steps too.

## 2. Make the jailbreak permanent

On 9.3.5 Carbon's jailbreak is gone after a restart until you add the
[iocaste](https://github.com/staturnzz/iocaste) untether.

1. Open Cydia and let it load its sources. Certificate or SSL errors here mean
   the profile from step 1 is missing: install it, then refresh.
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

### Optional: Let's Encrypt

Only if your photo server uses a Let's Encrypt certificate **and** you skipped
"Install certs" in step 1; that profile already includes Let's Encrypt's root.

1. In Safari on the iPad open <https://letsencrypt.org/certs/isrgrootx1.der>
   (ISRG Root X1). If the page does not load, mail yourself the file or serve it
   over plain `http://` from your network.
2. Install the profile it opens. It is listed in Settings > General > Profiles.

The server must also offer TLS 1.2. With plain `http://` none of this is needed.

### Certificates

"Install certs" is a profile called *Hanabi's Updated Root CA's*. When checked in
December 2026 it held 38 certificates and no other settings: roots of DigiCert,
GeoTrust, USERTrust, Amazon, Comodo, Entrust, Starfield, GlobalSign, Google and
Let's Encrypt (ISRG Root X1 and X2), and Apple's own. Its ISRG Root X1 is the
official one, SHA-256 `96:BC:EC:06:26:49:76:F3:...:DF:08:C6`.

It comes from a third party over plain HTTP, and the iPad will trust every site
these certificates vouch for. To remove it: Settings > General > Profiles.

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

Run `./build.sh` and this again to update; settings and photos stay.

### Uninstall

```bash
./uninstall.sh IPAD_IP
```

This takes off the app, its background job, its settings and the photos saved on
the iPad. Add `keep` after the address to leave settings and photos for a later
install. The jailbreak, OpenSSH and your server stay as they are.

## Using it

- **Tap** for Previous, Pause, Next, Albums and Settings. **Swipe** to go back and forth.
- **Settings > Photo sources**: tap one to change or delete it, or add another.
  An address is what you would open in Safari, with options such as `?album_id=...`.
  All its photos start downloading at once; the list shows how far it is.
- **Settings > Album to show** is the default, also after a restart: *All albums*,
  one of them, or a mix. *New mix* saves a combination under a name; (i) changes it.
- **Albums**, after a tap on the photo, shows another one just for now.
- **Settings > Dark at night** blacks the screen. A tap wakes it for two
  minutes. With Auto-Brightness off it also turns the backlight to its lowest.
- **Auto-Brightness** keeps working (Settings app > Display & Brightness): the
  app never changes the brightness while it is on.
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
versions from the page itself; photos from `proxy.php`, cut to this screen,
one at a time and only those not on the iPad yet: every source for the orientation
in use first, then all of them for the other one. The slideshow plays from the
iPad and never waits for this; every source that is on is kept, shown or not.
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

- **See the screen from the Mac:** `./snapshot.sh IPAD_IP`, or with
  `settings`, `albums` or `mix` after it.
- **Install fails right after a restart:** give the iPad a minute, run it again.
- **"certificate" or "secure connection" errors under a source:** install the
  certificates, from [step 1](#1-jailbreak) or [Let's Encrypt's alone](#optional-lets-encrypt).
- **Cydia shows certificate errors for its sources:** the profile from [step 1](#1-jailbreak) is missing.
- **"no photo list there":** the address opens something else, such as a login page.
- **The iPad restarts for ever:** restore it with
  [Legacy iOS Kit](https://github.com/LukeZGD/Legacy-iOS-Kit/wiki/Restore-32-bit-Device).
  This erases it; start again at step 1.
