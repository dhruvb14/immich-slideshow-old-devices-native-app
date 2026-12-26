# Photo Frame for old iPads and Android tablets

Gives an old tablet a second life as a photo frame. It shows the photos of one or more
[immich-slideshow-old-devices](https://github.com/damarte/immich-slideshow-old-devices)
servers, keeps them on the device, and comes back by itself after a crash or a restart.

| | Android | iPad |
|---|---|---|
| **Works on** | Android 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 and 16, also the Go edition, any processor | iPad 2, iPad 3, iPad 4 and the first iPad mini, with iOS 9.0 to 9.3.6 ([what is tried](#install-on-an-old-ipad)) |
| **You need** | nothing else | a jailbreak, once |
| **Takes** | a few minutes | about 15 minutes, longer if the jailbreak takes many tries |
| **Start here** | **[Install on Android](#install-on-android)** | **[Install on an old iPad](#install-on-an-old-ipad)** |

Nothing to build, no computer and no developer account: both install on the tablet itself.

> [!IMPORTANT]
> **It needs a running
> [immich-slideshow-old-devices](https://github.com/damarte/immich-slideshow-old-devices)
> server**, by [David Martínez (@damarte)](https://github.com/damarte). Follow
> [its installation guide](https://github.com/damarte/immich-slideshow-old-devices#installation)
> first, and check that the slideshow opens in a browser. That address is what you give
> this app. It does not talk to Immich directly.

> [!TIP]
> **Recommended, not required: set `RESTRICT_TO_ENABLED=true` on that server.** Old devices no
> longer get security updates, so do not trust them with more than they need. Without it, anyone who
> can open the server can see any other album of yours whose ID they know, and your favorites, by
> naming it in the address. With it, the server only lists the albums you enabled there. It needs a
> server newer than 2.4.0, and this app works the same with it.
>
> Set `MANAGEMENT_USER` and `MANAGEMENT_PASSWORD`, too, or anyone on your network can switch it off
> again. It is no login: a photo whose ID is known can still be opened. More in the server's
> [security notes](https://github.com/damarte/immich-slideshow-old-devices#security-notes).

<details>
<summary><b>What it can do</b></summary>

- Plays from the device's own storage, so it keeps going without Wi-Fi or a server
- Checks for new photos on a schedule and removes the ones you removed
- Any number of sources, added, changed and switched off on the device
- Pin one album, show them all, or save mixes of several
- One server can feed several frames: its albums appear by themselves, and each frame shows the ones you pick (needs a server newer than 2.4.0)
- Storage limit: albums that do not fit are streamed ahead, thousands of photos deep
- Says so when a server has been away for 15 minutes, unless you turn that off
- Slide time, crossfade, shuffle, and a black screen at night
- [Remote control](docs/remote-control.md) from a web page, from Home Assistant, or over HTTPS for scripts; off unless switched on
- Portrait and landscape: photos for both are downloaded up front, so turning the
  device needs no server

</details>

## Install on Android

### Step 1: Download and open the app

On the tablet itself:

1. Open the **[latest release](https://github.com/dhruvb14/immich-slideshow-old-devices-native-app/releases/latest)** in its browser.
2. Under **Assets**, tap **PhotoFrame-VERSION.apk**, and open it when it has downloaded.
3. Android asks once to allow installing from the browser: allow it, go back, and tap
   **Install**.

### Step 2: Keep it on screen

In the app: **Settings > Be the home screen**, and pick Photo Frame in the list
Android shows. The frame then opens after a restart, after a crash and with the Home
button. To get the usual home screen back: **Go back to Android's home screen**, same place.

- **Android 10 and newer:** do this. After a restart, or once you have left it, the app
  may not open itself any other way.
- **Android 5 to 9:** not needed. The app comes back by itself after a restart or a
  crash, and 5 minutes after you leave it.

<details>
<summary><b>Also worth doing: screen lock and other kiosk apps</b></summary>

- Switch off the screen lock (Android's Settings > Security), or the device waits
  for the code after a restart.
- Switch off other kiosk apps, such as Fully Kiosk Browser: they come to the front too.

</details>

Now [add your servers](#add-your-servers).

<details>
<summary><b>Update or uninstall it</b></summary>

**Update:** download and open the newer APK the same way. Settings and photos stay. Or let
[Obtainium](https://github.com/ImranR98/Obtainium) do it: add
`https://github.com/dhruvb14/immich-slideshow-old-devices-native-app` there, and it
offers each new release.

**Uninstall:** as any other app. Its settings and photos go with it.

</details>

## Install on an old iPad

For the iPads with a 32-bit processor that run iOS 9: **iPad 2, iPad 3, iPad 4 and the first
iPad mini**. Settings > General > About shows the version. We use it on an iPad 2 with iOS
9.3.5. The other three should work the same, but nobody has tried them yet: please
[tell us](https://github.com/dhruvb14/immich-slideshow-old-devices-native-app/issues) how it
goes. On the sharper screens of the iPad 3 and 4, photos are shown at 1024x768.

An iPad 4 that has iOS 10 cannot use it, and the very first iPad stops at iOS 5.

### Step 1: Jailbreak the iPad

Done on the iPad itself, once. At the end it has Cydia, a jailbreak that survives a
restart. **Both already there? Go to
[step 2](#step-2-install-the-app).**

<details>
<summary><b>Show the jailbreak steps</b></summary>

#### Jailbreak step 1: Jailbreak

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
  again at number 2. The certificates stay installed.

If it never works, [EverPwnage](https://ios.cfw.guide/installing-everpwnage) is
an app that does the same and can install the next two steps too.

#### Jailbreak step 2: Make the jailbreak permanent

**Only for iOS 9.3.5 and 9.3.6.** On 9.3.4 and older, Carbon's jailbreak already
survives a restart: go on to [step 2](#step-2-install-the-app). Settings > General > About shows
the version.

On 9.3.5 and 9.3.6 Carbon's jailbreak is gone after a restart until you add the
[iocaste](https://github.com/staturnzz/iocaste) untether.

1. Open Cydia and let it load its sources. Some it comes with are no longer online:
   errors about those are fine, carry on. Certificate or SSL errors mean the profile from
   jailbreak step 1 is missing: install it, then refresh.
2. Search for **iocaste untether**, install it.
   **Do not leave Cydia or cut the power while it installs** (up to 5 minutes):
   an interrupted install can leave the iPad restarting for ever, and only a
   restore, which erases it, helps then.
3. Restart when asked. Then turn the iPad off and on once more: if Cydia still
   opens, the jailbreak is permanent.

#### About the certificates

"Install certs" is a profile called *Hanabi's Updated Root CA's*. When checked in
December 2026 it held 38 certificates and no other settings: roots of DigiCert,
GeoTrust, USERTrust, Amazon, Comodo, Entrust, Starfield, GlobalSign, Google and
Let's Encrypt (ISRG Root X1 and X2), and Apple's own. Its ISRG Root X1 is the
official one, SHA-256 `96:BC:EC:06:26:49:76:F3:...:DF:08:C6`.

It comes from a third party over plain HTTP, and the iPad will trust every site
these certificates vouch for. To remove it: Settings > General > Profiles.

</details>

### Step 2: Install the app

On the iPad, which needs the internet for this:

1. Open **<https://dhruvb14.github.io/immich-slideshow-old-devices-native-app/>** in Safari
   and tap **Add it to Cydia**. Or in Cydia go to **Sources > Edit > Add** and enter that
   address.

   **Errors about other sources are fine: carry on.** Some that Cydia comes with are no
   longer online. Only an error that names `dhruvb14.github.io` matters.
2. In Cydia, search for **Photo Frame**, tap **Install**, then **Confirm**. Cydia also gets
   the two small tools the app needs.

The app then opens by itself. Now [add your servers](#add-your-servers).

<details>
<summary><b>Update or uninstall it</b></summary>

**Update:** in Cydia, under **Changes**. New versions appear there. Settings and photos
stay.

**Uninstall:** in Cydia, under Installed. Settings and photos stay on the iPad then; to
remove those too, use `uninstall.sh` from [the source](#build-from-source).

</details>

<details>
<summary><b>Install it from a computer instead</b></summary>

For example when the iPad is kept off the internet once it is jailbroken. It needs OpenSSH:
search for it in Cydia and install it. Then, on a computer in the same network, this downloads the latest release and
installs it. Put the iPad's address, from its Settings > Wi-Fi > (i), in place of
`IPAD_IP`.

**Mac or Linux**, in a terminal:

```bash
curl -fsSLO https://raw.githubusercontent.com/dhruvb14/immich-slideshow-old-devices-native-app/main/install-ipad.sh
```

```bash
bash install-ipad.sh IPAD_IP
```

**Windows 10 or newer**, in PowerShell or the Command Prompt:

```bash
curl.exe -fsSLO https://raw.githubusercontent.com/dhruvb14/immich-slideshow-old-devices-native-app/main/install-ipad.cmd
```

```bash
.\install-ipad.cmd IPAD_IP
```

The first time, answer `yes` when it asks whether to connect. The password is the iPad's,
`alpine` unless you changed it. Nothing shows while you type it.

**Change the iPad's passwords** once OpenSSH is on it: everyone knows `alpine`. On the
computer:

```bash
ssh -oHostKeyAlgorithms=+ssh-rsa root@IPAD_IP
```

Then type `passwd` for the first password, and `passwd mobile` for the second.

**Update:** run the installer again.

**By hand,** without the script: download `PhotoFrame-VERSION-ios9.deb` from the
[latest release](https://github.com/dhruvb14/immich-slideshow-old-devices-native-app/releases/latest),
and on a Mac or Linux:

```bash
ssh -oHostKeyAlgorithms=+ssh-rsa root@IPAD_IP "cat > /tmp/p.deb && dpkg -i /tmp/p.deb" < PhotoFrame-VERSION-ios9.deb
```

The package is signed on the iPad itself, by `ldid`, which only a jailbroken iPad accepts.
So nothing expires after 7 days, but the jailbreak has to stay active.

</details>

<details>
<summary><b>A newer iPad or iPhone?</b></summary>

**You are on your own here.** The download does not run on it: it is for old
32-bit processors and needs the jailbreak, to be installed at all and to come back by
itself. The code is here if you want to build a version without those parts, with
Xcode and your own signing; that is neither tested nor supported. The easy way: a newer
device shows the
[immich-slideshow-old-devices](https://github.com/damarte/immich-slideshow-old-devices)
page in its browser just fine.

</details>

## Using the app

The same on both systems. The pictures come from the automatic
[screenshot tests](docs/testing.md#screenshots), with made-up photos. The iPad ones
are from a newer iOS, so yours looks slightly different.

### The slideshow

| iPad | Android |
|---|---|
| <img src="test/screenshots/ios/bar.png" width="300" alt="iPad: a photo with the bar at the bottom: Previous, Pause, Next, Albums, Settings"> | <img src="test/screenshots/android-21/bar.png" width="250" alt="Android: a photo with the bar at the bottom: Previous, Pause, Next, Albums, Settings"> |

**Tap** the photo for the bar with Previous, Pause, Next, Albums and Settings.
**Swipe** to go back and forth.

### Add your servers

| iPad | Android |
|---|---|
| <img src="test/screenshots/ios/settings.png" width="300" alt="iPad: Settings with the photo sources and the album to show"> | <img src="test/screenshots/android-21/settings.png" width="250" alt="Android: Settings with the photo sources and the album to show"> |

**Settings > Add a source...** takes a name and the address of your
immich-slideshow-old-devices server, as you open it in a browser. Its photos
download at once, and the list shows how far it is. Tap a source to change or
delete it.

<details>
<summary><b>Choose what to show</b></summary>

| iPad | Android |
|---|---|
| <img src="test/screenshots/ios/mix.png" width="300" alt="iPad: making a mix: a name and the albums in it"> | <img src="test/screenshots/android-21/mix.png" width="250" alt="Android: making a mix: a name and the albums in it"> |

- **The default** is under Settings > Album to show: all albums, one, or a mix.
- **A mix** combines several: **New mix...**, a name, tap the albums, Save. To change
  it later, tap the (i) next to it on the iPad, **Change** on Android.
- **Just for now:** tap the photo, then **Albums**. The default is back after a
  restart.

</details>

<details>
<summary><b>Storage, timing and new photos</b></summary>

| iPad | Android |
|---|---|
| <img src="test/screenshots/ios/storage.png" width="300" alt="iPad: Settings for storage, the slideshow and new photos"> | <img src="test/screenshots/android-21/storage.png" width="250" alt="Android: Settings for storage, the slideshow and new photos"> |

Further down in Settings: how much space photos may take, seconds per photo,
crossfade, shuffle, how often to look for new photos, and when the screen goes
black at night. Albums that do not fit are streamed ahead by themselves.

</details>

<details>
<summary><b>When the server is away</b></summary>

| iPad | Android |
|---|---|
| <img src="test/screenshots/ios/offline.png" width="300" alt="iPad: a photo with a thin red line at the top: Server offline"> | <img src="test/screenshots/android-21/offline.png" width="250" alt="Android: a photo with a thin red line at the top: Server offline"> |

After 15 minutes without a server a red line says so. The saved photos keep
playing. For a frame that is meant to be offline, switch off **Show "Server
offline"** in Settings.

</details>

<details>
<summary><b>Control it from another device</b></summary>

| iPad | Android |
|---|---|
| <img src="test/screenshots/ios/remote.png" width="300" alt="iPad: Settings with the switch, address, token and key of the remote control"> | <img src="test/screenshots/android-21/remote.png" width="250" alt="Android: Settings with the switch, address, token and key of the remote control"> |

At the end of Settings, **Control over the network** lets a script see what the frame shows,
page, pause, change the album and every setting. Off unless you switch it on, and for the
home network only. **Show in Home Assistant**, just above, connects the frame to your MQTT
broker, and it appears there as a device. Both: [docs/remote-control.md](docs/remote-control.md).

</details>

<details>
<summary><b>Leaving the app</b></summary>

- **iPad, and Android 5 to 9:** press Home. The frame opens again by itself after 5
  minutes. For longer, tap **Stay away for 30 minutes** in Settings first.
- **For good, on both:** Settings > **Stay away until I switch it back on**. Nothing opens
  the frame by itself then, not even a restart. Its icon still does, and **Bring the frame
  back as usual** in Settings ends it. As the home screen on Android, this also goes back
  to the usual one until then.
- **Android, as the home screen:** Settings > **Open another app...** The Home button
  brings the frame back.
- **Android, back to the usual home screen:** Settings > **Go back to Android's home
  screen**. It opens at once, and the Home button leads there again. On Android 5 to 9
  the frame still comes back after 5 minutes.

</details>

**Every feature in detail:** [docs/features.md](docs/features.md)

## Troubleshooting

<details>
<summary><b>Show common problems and their fixes</b></summary>

**Both**

- **"no photo list there":** the address opens something else, such as a login page.
- **"certificate" or "secure connection" errors under a source:** check the device's
  date and the server's certificate. On an iPad, "Install certs" in the
  [jailbreak's step 1](#step-1-jailbreak-the-ipad) must be done. On Android there is
  nothing to install for Let's Encrypt, not even on Android 5: the app brings its root
  certificate.

**iPad**

- **The computer's installer says that `ldid` or `uikittools` is missing:** install **Link Identity
  Editor** or **UIKit Tools** in Cydia, and run it again.
- **Install fails right after a restart:** give the iPad a minute, run it again.
- **Cydia shows errors for some sources:** fine, as some it comes with are no longer online.
- **Cydia shows certificate errors:** the certificates from
  the [jailbreak's step 1](#step-1-jailbreak-the-ipad) are missing.
- **The iPad restarts for ever:** restore it with
  [Legacy iOS Kit](https://github.com/LukeZGD/Legacy-iOS-Kit/wiki/Restore-32-bit-Device).
  This erases it; start again with the jailbreak.

**Android**

- **"App not installed":** an APK you built yourself is on it. The two have different
  signing keys, so uninstall that one first; its settings and photos go with it.
- **The frame does not come back after a restart:** see
  [Keep it on screen](#step-2-keep-it-on-screen).

</details>

## Build from source

Only to change the app: to use it, take the [download](#install-on-android). The iPad
app needs a Mac. The Android app builds on Linux, on Windows with
[WSL](https://learn.microsoft.com/windows/wsl/install), or on a Mac. Both begin with the
code:

```bash
git clone https://github.com/dhruvb14/immich-slideshow-old-devices-native-app.git
```

```bash
cd immich-slideshow-old-devices-native-app
```

<details>
<summary><b>Build for Android</b></summary>

You need a JDK (11 or newer) and the Android SDK with `platforms;android-34`, its
build-tools and platform-tools. No Android Studio, no Gradle. On Windows, all of it inside
WSL.

```bash
android/build.sh
```

The result is `build/android/PhotoFrame.apk`. **Copy it to the device and open it there**,
or install it with adb. For that, tap **Build number** seven times in the device's
Settings > About, which adds **Developer options**. Then one of these:

**By USB.** Switch on **USB debugging** in Developer options, connect the device, and allow
this computer on its screen. WSL does not see USB devices by itself: use Wi-Fi there.

```bash
android/install.sh
```

**By Wi-Fi, Android 11 and newer.** Both on the same network.

1. In Developer options switch on **Wireless debugging**, then tap those words to open
   its page.
2. Tap **Pair device with pairing code**. A window shows an address with a port and a
   6-digit code. Leave it open; the code is new each time.
3. On the computer, with that address, and type the code when asked:

   ```bash
   adb pair ADDRESS:PORT
   ```

4. Install with the address on the Wireless debugging page itself. **Its port is
   another one** than for pairing:

   ```bash
   android/install.sh ADDRESS:PORT
   ```

Wireless debugging can be off again after a restart, and its port changes: look at its page.

**To update,** run `git pull`, `android/build.sh` and install again, on the same computer.
Each signs with a key of its own, and Android only takes updates with the same key. So
changing between your own APK and the download needs an uninstall first, which removes
settings and photos.

**See the screen from the computer:** `adb exec-out screencap -p > screen.png`

</details>

<details>
<summary><b>Build for the iPad (Mac only)</b></summary>

You need Apple's Command Line Tools (`xcode-select --install`). No Xcode, no iOS SDK, no
Theos, no Apple developer account. The iPad has to be
[jailbroken](#step-1-jailbreak-the-ipad) and have OpenSSH from Cydia. Change its passwords:
see *Install it from a computer instead* [above](#step-2-install-the-app).

1. Build it:

   ```bash
   ./build.sh
   ```

2. Put your key on the iPad, once. It asks for the root password:

   ```bash
   ./setup-ssh.sh IPAD_IP
   ```

3. Install. The app opens by itself:

   ```bash
   ./install.sh IPAD_IP
   ```

**To update,** run `git pull`, `./build.sh` and `./install.sh IPAD_IP`. Settings and photos
stay. A different key: `KEY=~/.ssh/other ./install.sh ...`

**To uninstall,** `./uninstall.sh IPAD_IP` takes off the app, its background job, its
settings and the photos saved on the iPad. Add `keep` after the address to leave settings
and photos for a later install. The jailbreak, OpenSSH and your server stay as they are.

**See the screen from the Mac:** `./snapshot.sh IPAD_IP`, or with `settings`, `storage`,
`albums` or `mix` after it.

</details>

<details>
<summary><b>Put your albums in from the start</b></summary>

You can add your servers on the device after installing. Or put them in a file of your
own, which `install.sh` and `android/install.sh` copy to the device:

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

Both copy it only to a device that has no settings yet. One
that has some keeps its own: change those in the app, or uninstall it first to start
over.

</details>

## How it works

<details>
<summary><b>Show the technical details</b></summary>

| | |
|---|---|
| **iPad** (Objective-C, C) | |
| `src/Store.m` | settings, cache, syncing |
| `src/main.m`, `src/Settings.m` | slideshow, settings screen |
| `web/page.html` | the web page both apps serve |
| `src/Remote.m`, `src/Tls.m` | [remote control](docs/remote-control.md), its key and encryption |
| `src/Mqtt.m` | the connection to Home Assistant |
| `src/keeper.c` | `immichframe-keeper`, a root LaunchDaemon that keeps the app on screen |
| `src/UIKitMini.h`, `stubs/` | the little of UIKit used here, and link stubs |
| `pkg/` | Info.plist, icon (also Android's), the daemon's plist and entitlements |
| **Android** (Java, no libraries) | in `android/src/org/immichframe/app/` |
| `Store.java` | the same as `Store.m` |
| `FrameActivity.java`, `SettingsPanel.java` | slideshow, settings screen |
| `Remote.java`, `Identity.java`, `Mqtt.java` | the same as `Remote.m`, `Tls.m` and `Mqtt.m` |
| `Keeper.java`, `BootReceiver.java` | notice a hang, and open the app again |
| `Certs.java` | Let's Encrypt's root for Android before 7.1 |

**Syncing.** The photo list comes from the server's `manifest.php`, or on older
versions from the page itself; photos from `proxy.php`, cut to this screen,
one at a time and only those not on the device yet: every source for the orientation
in use first, then all of them for the other one. The slideshow plays from the
device and never waits for this; every source that is on is kept, shown or not.
A server that fails to read one album answers with a shorter list, not an error,
so a photo is deleted only after 3 checks in a row without it, or 24 when more
than half would go.

**Staying up on the iPad.** The app writes a heartbeat from its main thread every 5 seconds.
The keeper opens the app when it is not running, kills and reopens it after 60
seconds without a beat, and brings it back 5 minutes after Home.

**Staying up on Android.** The app watches its own main thread and ends itself after
60 seconds without a beat. As the home screen, Android opens it again; before
Android 10 an alarm does, set a little ahead all the time the app runs.

**Building for Android without Gradle.** `android/build.sh` calls the SDK's own tools
one after another. No native code, so one APK of about 90 KB fits every processor.

**Building for the iPad without an iOS SDK.** Apple's compiler still emits armv7, but no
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

**Releases.** Publish a release on GitHub, and merge the pull request that opens. GitHub
builds both apps and adds them: [docs/releasing.md](docs/releasing.md).

**Testing.** `test/all.sh` runs every test on a Mac: the logic, the builds and a
screenshot comparison, against a fake server with made-up photos. GitHub repeats
them for each pull request: [docs/testing.md](docs/testing.md).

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
