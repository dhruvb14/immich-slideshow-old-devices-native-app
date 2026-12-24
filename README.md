# Photo Frame for old iPads

**About 15 minutes per iPad, jailbreak and app together**, not counting the setup of
the [server](#requirements) it needs. Longer if the jailbreak takes many tries.
*(Aside: building the app takes about a second on an M1 Mac.)*

A native photo frame app for a jailbroken iPad 2 on iOS 9. It shows the
photos of one or more
[immich-slideshow-old-devices](https://github.com/damarte/immich-slideshow-old-devices)
servers, keeps them on the iPad, and comes back by itself after a crash, a hang
or a restart.

> [!IMPORTANT]
> **This app needs a running
> [immich-slideshow-old-devices](https://github.com/damarte/immich-slideshow-old-devices)
> server**, by [David Martínez (@damarte)](https://github.com/damarte). It does not
> talk to Immich directly and shows nothing without that server. See
> [Requirements](#requirements).

- Plays from the iPad's own storage, so it keeps going without Wi-Fi or a server
- Checks for new photos on a schedule and removes the ones you removed
- Any number of sources, added, changed and switched off on the iPad
- Pin one album, show them all, or save mixes of several
- Storage limit: albums that do not fit are streamed ahead, thousands of photos deep
- Says so when a server has been away for 15 minutes, unless you turn that off
- Slide time, crossfade, shuffle, and a black screen at night
- Portrait and landscape: photos for both are downloaded up front, so turning the
  iPad needs no server

**Works with:** the iPad 2 on iOS 9. Tested only on 9.3.5 (Wi-Fi model, iPad2,1,
A1395); every other iOS 9 version, 9.0 to 9.3.6, should work the same.

**Contents:** [Requirements](#requirements) · [1. Jailbreak](#1-jailbreak) · [2. Make it permanent](#2-make-the-jailbreak-permanent) ·
[3. OpenSSH](#3-openssh) · [4. Build](#4-build) · [5. Install](#5-install) ·
[Using it](#using-it) · [How it works](#how-it-works) · [Troubleshooting](#troubleshooting) ·
[Credits](#credits)

## Requirements

1. **[immich-slideshow-old-devices](https://github.com/damarte/immich-slideshow-old-devices),
   set up and running**, with its own access to your
   [Immich](https://github.com/immich-app/immich) server. Follow
   [its installation guide](https://github.com/damarte/immich-slideshow-old-devices#installation)
   first, and check that the slideshow opens in a browser. That address is what
   you give this app.
2. An iPad 2 on iOS 9 that can reach that server. Once photos are saved it
   can be away from it.
3. A Mac with Apple's Command Line Tools, to build and install.

## 1. Jailbreak

You do this at your own risk. Copy off anything you care about first, have the
Apple ID password at hand, and keep the iPad on power throughout.

There is no need to up- or downgrade: all of iOS 9 can be jailbroken permanently. iOS 8.4.1
is worse here, as it lacks the ciphers (AES-GCM) many HTTPS servers now insist on.

1. On the iPad, close all Safari tabs and other apps, **then restart it**. Starting
   fresh gives the best chance.
2. In Safari open `http://carbon.sep.lol` ([guide](https://ios.cfw.guide/using-carbon)).
3. **Tap "Install certs" at the very top of that page first**, and install the
   profile it opens (Install, passcode if asked, Install again). iOS 9's own
   certificates are too old for many of today's HTTPS sites, Cydia's repositories
   among them. [What is in it](#certificates).
4. Go back to the page in Safari and tap **Run**.
5. **Unless it crashes first, wait about 5 minutes, then press Home.** The page does not tell you when it is
   done. If **Cydia** is on the home screen, it worked. If not, try again.

**Expect it to fail a few times.** 5 to 10 tries are normal. On our iPads a
failed one changed nothing, and we could simply try again:

- The iPad crashes and restarts by itself: look for Cydia. If it is not there, open
  the page and tap **Run** again.
- Safari reloads the page with a crash notice in a bar at the top: tap **Run** again.
  If that notice **keeps coming back**, restart the iPad before the next try.
- After about 5 minutes there is no Cydia: go back to the page and tap **Run**
  again. It may still say "Waiting for exploiting to finish"; that tells you nothing.
- The iPad does not react, not even to Home: hold **Home + Power** until the Apple
  logo appears, then try again.
- Still nothing after several tries: close the tabs, restart the iPad and begin
  again at step 2. The certificates stay installed.

If it never works, [EverPwnage](https://ios.cfw.guide/installing-everpwnage) is
an app that does the same and can install the next two steps too.

## 2. Make the jailbreak permanent

**Only for iOS 9.3.5 and 9.3.6.** On 9.3.4 and older, Carbon's jailbreak already
survives a restart: go on to [step 3](#3-openssh). Settings > General > About shows
the version.

On 9.3.5 and 9.3.6 Carbon's jailbreak is gone after a restart until you add the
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

GitHub runs the build and the tests on every push ([docs/testing.md](docs/testing.md)).
Test the syncing and settings code on the Mac, against a fake server:

```bash
test/run.sh
```

## 5. Install

### Optional: set up your albums beforehand

You can add your servers on the iPad after installing. To have them there from
the start, put them in a file of your own:

```bash
cp sources.example.json sources.local.json
```

Edit `sources.local.json`:

```json
{
  "sources": [
    {"name": "Family", "url": "https://photos.example.com/"},
    {"name": "Trips", "url": "https://slideshow.example.com/?album_id=YOUR_ALBUM_ID"},
    {"name": "Pets", "url": "https://pets.example.com/"}
  ],
  "mixes": [
    {"name": "Everyone", "sources": ["Family", "Pets"]}
  ],
  "show": "Everyone"
}
```

- `sources`: a name of your choice and the address, as many as you like.
- `mixes` (optional): combinations of sources, by their names.
- `show` (optional): the album or mix to begin with. Without it, all of them.

**This file stays on your computer.** Git ignores it, like a `.env` file, so your
addresses do not end up in the repository. The app itself comes with none.

`install.sh` copies it to an iPad that has no settings yet. An iPad that has
some keeps its own: change those in the app, or [uninstall](#uninstall) first to
start over.

### Install

```bash
./install.sh IPAD_IP
```

Run `./build.sh` and this again to update; settings and photos stay.

No Apple developer account is needed, and nothing expires after 7 days: `ldid` on
the iPad signs the app locally, which only a jailbroken iPad accepts. So the app
needs the jailbreak to stay active, which is what [step 2](#2-make-the-jailbreak-permanent) is for.

### Uninstall

```bash
./uninstall.sh IPAD_IP
```

This takes off the app, its background job, its settings and the photos saved on
the iPad. Add `keep` after the address to leave settings and photos for a later
install. The jailbreak, OpenSSH and your server stay as they are.

## Using it

**Tap** the photo for Previous, Pause, Next, Albums and Settings; **swipe** to go
back and forth. Everything the app does is described in [docs/features.md](docs/features.md).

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
  `settings`, `storage`, `albums` or `mix` after it.
- **Install fails right after a restart:** give the iPad a minute, run it again.
- **"certificate" or "secure connection" errors under a source:** install the
  certificates, from [step 1](#1-jailbreak) or [Let's Encrypt's alone](#optional-lets-encrypt).
- **Cydia shows certificate errors for its sources:** the profile from [step 1](#1-jailbreak) is missing.
- **"no photo list there":** the address opens something else, such as a login page.
- **The iPad restarts for ever:** restore it with
  [Legacy iOS Kit](https://github.com/LukeZGD/Legacy-iOS-Kit/wiki/Restore-32-bit-Device).
  This erases it; start again at step 1.

## Credits

**[immich-slideshow-old-devices](https://github.com/damarte/immich-slideshow-old-devices)**
by [David Martínez (@damarte)](https://github.com/damarte) and its contributors
is the server behind this app and the reason it exists. It reads the albums from
Immich, picks the photos and prepares them for old screens; this app only fetches,
keeps and shows them. If you like the frame, give that project a star.

Also used, with thanks:

- [Project Cascadia](https://github.com/rzxvx/Project-Cascadia), for how to build
  an app for such an old iPad without an iOS SDK
- [Carbon](https://ios.cfw.guide/using-carbon) by @mineekdev and @staturnzdev, and
  [iocaste](https://github.com/staturnzz/iocaste) by staturnz, for the jailbreak

This is a separate project, not affiliated with immich-slideshow-old-devices or
Immich.
