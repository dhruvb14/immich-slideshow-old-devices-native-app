# Photo Frame for old iPads and Android tablets

**iPad: about 15 minutes, jailbreak and app together. Android: a few minutes**, not counting the setup of
the [server](#requirements) it needs. Longer if the jailbreak takes many tries.
*(Aside: building the app takes about a second on an M1 Mac.)*

A native photo frame app for a jailbroken iPad 2 on iOS 9, and for Android 5 and
newer. It shows the
photos of one or more
[immich-slideshow-old-devices](https://github.com/damarte/immich-slideshow-old-devices)
servers, keeps them on the device, and comes back by itself after a crash, a hang
or a restart.

> [!IMPORTANT]
> **This app needs a running
> [immich-slideshow-old-devices](https://github.com/damarte/immich-slideshow-old-devices)
> server**, by [David Martínez (@damarte)](https://github.com/damarte). It does not
> talk to Immich directly and shows nothing without that server. See
> [Requirements](#requirements).

- Plays from the device's own storage, so it keeps going without Wi-Fi or a server
- Checks for new photos on a schedule and removes the ones you removed
- Any number of sources, added, changed and switched off on the device
- Pin one album, show them all, or save mixes of several
- Storage limit: albums that do not fit are streamed ahead, thousands of photos deep
- Says so when a server has been away for 15 minutes, unless you turn that off
- Slide time, crossfade, shuffle, and a black screen at night
- Portrait and landscape: photos for both are downloaded up front, so turning the
  device needs no server

**Works with, iPad:** the iPad 2 on iOS 9. Tested only on 9.3.5 (Wi-Fi model, iPad2,1,
A1395); every other iOS 9 version, 9.0 to 9.3.6, should work the same.

**Works with, Android:** one APK for Android 5.0 and newer, any processor, also the
Go edition. Tested on an Android 14 Go tablet and in an emulator with Android 5.0.

## Contents

| | | |
|---|---|---|
| | [Requirements](#requirements) | what you need first |
| **iPad 1** | [Jailbreak the iPad](#part-1-jailbreak-the-ipad) | once per iPad; skip it if yours already is |
| **iPad 2** | [Build and install the app](#part-2-build-and-install-the-app) | on the Mac |
| **Android** | [Build, install and keep it on screen](#android) | instead of parts 1 and 2 |
| **Then** | [Using the app](#part-3-using-the-app) | a walkthrough with pictures |
| | [Troubleshooting](#troubleshooting) · [How it works](#how-it-works) · [Credits](#credits) | |

## Requirements

1. **[immich-slideshow-old-devices](https://github.com/damarte/immich-slideshow-old-devices),
   set up and running**, with its own access to your
   [Immich](https://github.com/immich-app/immich) server. Follow
   [its installation guide](https://github.com/damarte/immich-slideshow-old-devices#installation)
   first, and check that the slideshow opens in a browser. That address is what
   you give this app.
2. An iPad 2 on iOS 9, or a device with Android 5 or newer, that can reach that
   server. Once photos are saved it can be away from it.
3. For an iPad: a Mac with Apple's Command Line Tools, to build and install.
   For Android: a Mac or Linux computer with Java and the Android SDK.

## Part 1: Jailbreak the iPad

Done on the iPad itself, once. At the end it has Cydia, a jailbreak that survives a
restart, and OpenSSH, which part 2 needs. **All three already there? Go to
[part 2](#part-2-build-and-install-the-app).**

<details>
<summary><b>Show the jailbreak steps</b></summary>

### Step 1: Jailbreak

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
   among them. What is in it: see *About the certificates* below.
4. Go back to the page in Safari and tap **Run**.
5. **Unless it crashes first, wait about 5 minutes, then press Home.** The page
   does not tell you when it is done. If **Cydia** is on the home screen, it worked. If not, try again.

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

### Step 2: Make the jailbreak permanent

**Only for iOS 9.3.5 and 9.3.6.** On 9.3.4 and older, Carbon's jailbreak already
survives a restart: go on to step 3. Settings > General > About shows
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

### Step 3: Install OpenSSH

1. In Cydia, search for **OpenSSH** and install it.
2. Find the iPad's address in Settings > Wi-Fi > (i), and reserve it in your router.

The iPad's passwords are still the ones everyone knows. Part 2 begins with
changing them, so do not stop here.

### Optional: Let's Encrypt

Only if your photo server uses a Let's Encrypt certificate **and** you skipped
"Install certs" in step 1 above; that profile already includes Let's Encrypt's root.

1. In Safari on the iPad open <https://letsencrypt.org/certs/isrgrootx1.der>
   (ISRG Root X1). If the page does not load, mail yourself the file or serve it
   over plain `http://` from your network.
2. Install the profile it opens. It is listed in Settings > General > Profiles.

The server must also offer TLS 1.2. With plain `http://` none of this is needed.

### About the certificates

"Install certs" is a profile called *Hanabi's Updated Root CA's*. When checked in
December 2026 it held 38 certificates and no other settings: roots of DigiCert,
GeoTrust, USERTrust, Amazon, Comodo, Entrust, Starfield, GlobalSign, Google and
Let's Encrypt (ISRG Root X1 and X2), and Apple's own. Its ISRG Root X1 is the
official one, SHA-256 `96:BC:EC:06:26:49:76:F3:...:DF:08:C6`.

It comes from a third party over plain HTTP, and the iPad will trust every site
these certificates vouch for. To remove it: Settings > General > Profiles.

</details>

## Part 2: Build and install the app

Done on the Mac. `IPAD_IP` stands for the iPad's address.

### Step 1: Get the code and build it

You need Apple's Command Line Tools (`xcode-select --install`). No Xcode, no iOS
SDK, no Theos.

```bash
git clone https://github.com/dhruvb14/immich-slideshow-old-devices-native-app.git
cd immich-slideshow-old-devices-native-app
./build.sh
```

### Step 2: Let the Mac into the iPad

1. Put your key on the iPad. It asks for the root password, `alpine` unless you
   changed it:

   ```bash
   ./setup-ssh.sh IPAD_IP
   ```

2. **Change both default passwords.** Everyone knows `alpine`.

   ```bash
   ssh -oHostKeyAlgorithms=+ssh-rsa -oPubkeyAcceptedAlgorithms=+ssh-rsa root@IPAD_IP
   ```

   Then on the iPad: `passwd`, and `passwd mobile`.

The two `ssh-rsa` options are needed because the iPad's OpenSSH 6.7 is older than
what a current Mac accepts by default. A different key: `KEY=~/.ssh/other ./install.sh ...`

### Step 3: Set up your albums (optional)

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

### Step 4: Install

```bash
./install.sh IPAD_IP
```

The app opens by itself. To update later, run `git pull`, `./build.sh` and this
again; settings and photos stay.

No Apple developer account is needed, and nothing expires after 7 days: `ldid` on
the iPad signs the app locally, which only a jailbroken iPad accepts. So the app
needs the jailbreak to stay active, which is what step 2 of
[part 1](#part-1-jailbreak-the-ipad) is for.

### Uninstall

```bash
./uninstall.sh IPAD_IP
```

This takes off the app, its background job, its settings and the photos saved on
the iPad. Add `keep` after the address to leave settings and photos for a later
install. The jailbreak, OpenSSH and your server stay as they are.

## Android

No jailbreak and no root. `ADDRESS` stands for the device's IP address.

### Step 1: Get the code and build it

You need a JDK (11 or newer) and the Android SDK with `platforms;android-34` and
its build-tools. No Android Studio, no Gradle.

```bash
git clone https://github.com/dhruvb14/immich-slideshow-old-devices-native-app.git
cd immich-slideshow-old-devices-native-app
android/build.sh
```

The result is `build/android/PhotoFrame.apk`. To have your servers in it from the
start, fill in `sources.local.json` as in
[part 2, step 3](#step-3-set-up-your-albums-optional).

### Step 2: Install

1. On the device: Settings > About, tap **Build number** seven times. Then in
   Developer options switch on **USB debugging**.
2. Connect it by USB, allow this computer on its screen, and:

   ```bash
   android/install.sh
   ```

   Over the network instead, once `adb` works there: `android/install.sh ADDRESS`

You can also copy the APK to the device and open it there. Android then asks to
allow installing from that app.

Later versions install over it and keep settings and photos, when built on the
same computer: each has a signing key of its own.

### Step 3: Keep it on screen

In the app: **Settings > Be the home screen**, and pick Photo Frame in the list
Android shows. The frame then opens after a restart, after a crash and with the Home
button. To use another app: **Settings > Open another app...**. Switch it off to get
the usual home screen back.

- **Android 10 and newer:** do this. They do not let an app open itself any other way.
- **Android 5 to 9:** not needed. The app comes back by itself after a restart or a
  crash, and 5 minutes after you leave it.

Also switch off the screen lock (Android's Settings > Security), or the device waits
for the code after a restart.

Let's Encrypt certificates work on every version: the app brings the root
certificate that Android before 7.1 lacks.

## Part 3: Using the app

The pictures come from the automatic [screenshot test](docs/testing.md#screenshots):
a newer iOS with made-up photos, so yours looks slightly different. The Android app
has the same screens, with **Change** in place of the (i).

### The slideshow

<img src="test/screenshots/ios/bar.png" width="300" alt="A photo with the bar at the bottom: Previous, Pause, Next, Albums, Settings">

**Tap** the photo for the bar with Previous, Pause, Next, Albums and Settings.
**Swipe** to go back and forth.

### Add your servers

<img src="test/screenshots/ios/settings.png" width="300" alt="Settings with the photo sources and the album to show">

**Settings > Add a source...** takes a name and the address of your
immich-slideshow-old-devices server, as you open it in a browser. Its photos
download at once, and the list shows how far it is. Tap a source to change or
delete it. Sources set up in part 2 are already here.

### Choose what to show

<img src="test/screenshots/ios/mix.png" width="300" alt="Making a mix: a name and the albums in it">
<img src="test/screenshots/ios/albums.png" width="300" alt="The Albums menu, to show another album for now">

- **The default** is under Settings > Album to show: all albums, one, or a mix.
- **A mix** combines several: **New mix...**, a name, tap the albums, Save.
- **Just for now:** tap the photo, then **Albums**. The default is back after a
  restart.

### Storage, timing and new photos

<img src="test/screenshots/ios/storage.png" width="300" alt="Settings for storage, the slideshow and new photos">

Further down in Settings: how much space photos may take, seconds per photo,
crossfade, shuffle, how often to look for new photos, and when the screen goes
black at night. Albums that do not fit are streamed ahead by themselves.

### When the server is away

<img src="test/screenshots/ios/offline.png" width="300" alt="A photo with a thin red line at the top: Server offline">

After 15 minutes without a server a red line says so. The saved photos keep
playing. For a frame that is meant to be offline, switch off **Show "Server
offline"** in Settings.

### Leaving the app

**iPad, and Android 5 to 9:** it opens again by itself 5 minutes after you press Home. For longer, tap **Stay
away for 30 minutes** in Settings first.

**Android, as the home screen:** Settings > Open another app... The Home button
brings the frame back.

**Every feature in detail:** [docs/features.md](docs/features.md)

## Troubleshooting

- **Android, see the screen:** `adb exec-out screencap -p > screen.png`
- **iPad, see the screen from the Mac:** `./snapshot.sh IPAD_IP`, or with
  `settings`, `storage`, `albums` or `mix` after it.
- **Install fails right after a restart:** give the iPad a minute, run it again.
- **"certificate" or "secure connection" errors under a source:** install the
  certificates, from [part 1](#part-1-jailbreak-the-ipad), step 1, or Let's Encrypt's alone (same part).
- **Cydia shows certificate errors for its sources:** the certificates from [part 1](#part-1-jailbreak-the-ipad), step 1, are missing.
- **"no photo list there":** the address opens something else, such as a login page.
- **The iPad restarts for ever:** restore it with
  [Legacy iOS Kit](https://github.com/LukeZGD/Legacy-iOS-Kit/wiki/Restore-32-bit-Device).
  This erases it; start again at part 1.

## How it works

<details>
<summary><b>Show the technical details</b></summary>

| | |
|---|---|
| `src/Store.m` | settings, cache, syncing |
| `src/main.m`, `src/Settings.m` | slideshow, settings screen |
| `src/keeper.c` | `immichframe-keeper`, a root LaunchDaemon that keeps the app on screen |
| `src/UIKitMini.h`, `stubs/` | the little of UIKit used here, and link stubs |
| `pkg/` | Info.plist, icon, the daemon's plist and entitlements |
| `android/` | the Android app: `Store.java` and `FrameActivity.java` do what `Store.m` and `main.m` do |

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

**Staying up on Android.** The app watches its own main thread and ends itself after
60 seconds without a beat. As the home screen, Android opens it again; before
Android 10 an alarm does, set a little ahead all the time the app runs.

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

**Testing.** GitHub runs the tests, the build and a screenshot comparison on every
push, against a fake server with made-up photos: [docs/testing.md](docs/testing.md).

</details>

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

## License

[MIT](LICENSE)
