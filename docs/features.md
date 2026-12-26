# What the app does

The app needs a running
[immich-slideshow-old-devices](https://github.com/damarte/immich-slideshow-old-devices)
server; it does not talk to Immich directly.

The behaviour below is meant to be the same on every system the app runs on.
What depends on the system is marked **iOS** or **Android**.

## Photo sources

*Settings > Photo sources.* A source is the address of an
[immich-slideshow](https://github.com/damarte/immich-slideshow-old-devices)
server, as you would open it in a browser, with options such as `?album_id=...`.
Any number of them.

- Adding one, changing its address or switching it on downloads it at once. The
  list shows how far it is.
- Tap one to rename, change or delete it, or to **switch it off and remove its
  photos** from this device.
- One that is off is neither shown nor checked. Its photos stay until removed.

### A server with several albums

A server newer than 2.4.0 says which albums it offers and which photos are in each. The
app takes that over at every check, so one server can feed several frames: give each the
same address and pick its album, with nothing to set up per album.

- With two albums or more, they are listed below their source, each with a switch for
  **this frame only**. One that is off is not shown, and its photos go from the device.
- They can be picked under *Album to show*, for now, in mixes and in Home Assistant like
  any other. A photo in two albums is saved once and comes once in **All albums**.
- An album added on the server appears by itself. One disabled there is no longer
  offered at the next check, and its photos go after 3 checks. If it was the default, all
  albums are shown until it is back.
- An album the server **could not load** just now, or that was deleted in Immich (3.0 or newer) but is
  still enabled on the server, keeps its photos here, however long it takes. Settings says
  so. To be rid of it, disable it on the server or switch it off on the frame.
- Older servers do not say this: there a source is one album, as before.

**To have new albums come in by themselves, pick the whole server**, not its albums:

| Picked, as the default or in a mix | New photos in its albums | New albums on that server |
|---|---|---|
| **All albums**: every server | by themselves | by themselves |
| A source: the whole server | by themselves | by themselves |
| One of its albums | by themselves | no |

The lists say so below its name: "All its albums, new ones too".
With only one source on, it is not listed next to its albums: **All albums** says the same.

**To keep a server to its albums**, set `RESTRICT_TO_ENABLED=true` there (off by default).
Without it, anyone who can open the server can name any other album in the address with
`?album_id=`. The app does not need that: give it the address without `album_id`. With
the restriction on, an address that names an album which is not enabled is refused as a
whole; the frame then says so and keeps what it has. It is no login: a photo whose id is
known can still be opened.

#### Why it works this way

- **One source is one server**, not one album: one address to enter, one check, and a
  photo in two albums is saved once. Settings from before stay as they are.
- **The app takes the whole list and picks from it**, instead of asking for single albums:
  with the restriction on, one that is no longer enabled would have all of them refused.
- **"Could not load" is not "gone".** Without a difference, a short failure of Immich
  would delete an album's photos from every frame. So the server lists an album that
  failed with `"error": true`, and leaves out one that is disabled.
- **Albums that are gone are deleted after 3 checks even if they were most of the
  photos**: the server has said so. Photos that go missing without a word
  [wait longer](#new-and-removed-photos).

How it came about: [issue #25](https://github.com/dhruvb14/immich-slideshow-old-devices-native-app/issues/25),
and on the server [#24](https://github.com/damarte/immich-slideshow-old-devices/pull/24) (which
album a photo is in), [#25](https://github.com/damarte/immich-slideshow-old-devices/issues/25) and
[#27](https://github.com/damarte/immich-slideshow-old-devices/pull/27) (the restriction).

## Albums and mixes

*Settings > Album to show* is the default, also after a restart: **All albums**,
one source, one of its albums, or a **mix**, a saved combination of these under a name. The (i)
next to a mix changes or deletes it.

Tap the photo, then **Albums**, to show another one for now: until you pick
again or the frame restarts. If the default is switched off or deleted, all
albums are shown.

## New and removed photos

*Settings > New photos.* The app asks each server for its list (every 15 minutes
unless changed) and downloads what is missing, one photo at a time, already cut
to the screen. Each is saved for portrait and landscape, so turning the device
needs no server. After an error it tries again in 2 minutes.

A photo that is no longer listed is deleted after 3 checks in a row, or 24 when
more than half would go: a server that fails to read one album sends a shorter
list, not an error. Newer servers say so ([above](#a-server-with-several-albums)), and
nothing of that album is deleted.

## Storage limit and streaming ahead

*Settings > Storage.* **Automatic** uses the free space but leaves 2 GB. A limit
in GB can be set instead; the 2 GB stay free in any case. A photo takes roughly
0.3 MB for both orientations, so 1 GB holds about 3,500.

When all albums fit, they are saved whole. When they do not, the frame **streams
ahead** by itself and Settings says so:

- Every source that is on gets an equal share; while only some of its albums are shown,
  the share is theirs. Small ones that need less are
  saved whole and leave the rest to the others.
- Photos not shown yet come first. Those that were shown make room for the next
  ones, at every check and as soon as a quarter of an album's share was shown.
- A photo is deleted only when its replacement has arrived. Without a server
  nothing is deleted: the saved ones play, then start over.
- In time every photo of the album comes by, each once before any comes back.

To have whole albums again, raise the limit or remove the photos of a source.
Streaming ends by itself when everything fits. Photos of sources that are off
count towards the limit too.

A limit can be passed by about 5% for a while. New limits take effect 3 seconds
after the last tap, so passing 1 GB on the way to 10 deletes nothing.

## Server offline

When a server has not answered for 15 minutes, a thin red line at the top says
**Server offline**, with the names if others still work. The app looks every 5
minutes, however long the interval for new photos is. The photos keep playing.

*Settings > New photos > Show "Server offline"* turns it off for good, for a
frame that lives where the server cannot be reached. `offlineMinutes` in
`config.json` changes the 15 minutes.

## Slideshow

*Settings > Slideshow:* time per photo, crossfade, shuffle. Without shuffle the
photos come in a fixed order.

A photo comes back only after all the others of what is showing were shown. The app
remembers which were, per source, also after a restart, turning the device, picking
another album or closing Settings.

- Photos that arrive during a round still get their turn in it.
- The last photo of a round is not the first of the next.
- *Previous* goes back to photos already shown.
- It is saved once a minute: after a power cut, the last minute may come again.
- When an album is streamed ahead, the round includes the photos of it that are not
  here yet. Without a server the saved ones make a round.

## Dark at night

Blacks the screen between two times. A tap wakes it for two minutes.

**iOS:** Auto-Brightness keeps working; the app never changes the brightness
while it is on. With it off, the backlight goes to its lowest at night.

**Android:** the brightness goes to its lowest at night, for this app only. The
device's own setting, automatic or not, is never changed.

## Staying on screen

The app comes back after a crash, a hang or a restart.

**iOS:** a background job, `immichframe-keeper`, opens it when it is gone (about
5 seconds), restarts it after 60 seconds without a sign of life, and brings it
back 5 minutes after Home.

**Android:** *Be the home screen* in Settings makes Android itself open it, at once,
after a restart, a crash and with the Home button. Android 10 and newer allow no
other way. On Android 5 to 9 the app also manages without: about 2 seconds after a
crash, within 2 minutes when Android ended it, and 5 minutes after it was left. A
hang ends after 60 seconds. After 5 crashes in a row, each within a minute of the
one before, it stops being the home screen, so that the device stays usable.

While it is the home screen, **Go back to Android's home screen** in Settings ends
that and opens the other one at once, by the name Android's own list has for it. With
several others that is the one used before Photo Frame, or Android asks when this is not
known. *Open another app...* starts with the other home screens, to see one just once.

### Staying away

In Settings, before leaving the app:

- **Stay away for 30 minutes**, also after a crash or a restart meanwhile.
- **Stay away until I switch it back on**: nothing opens the frame by itself, not after
  Home, a crash, a restart, a flat battery or an update of the app. It still opens from
  its icon and shows photos, and that does not end it. So that no frame is left like this
  by accident, a line at the top says so for 10 seconds whenever the slideshow opens or
  its bar is shown.

**Bring the frame back as usual** ends either. A hang while the frame is in use is ended
in any case, and the frame opened again.

**Android:** as the home screen, staying away gives that up and opens the other home
screen. Bringing the frame back switches *Be the home screen* on again, and Android may
ask which one to use. Android 10 and newer offer only the second choice, and only as the
home screen: they would not let the frame open after the 30 minutes.

## Remote control

*Settings > Remote control*, off unless you switch it on. Other devices in the home network
can then see what the frame shows, page, pause, change the album and the settings, look for
new photos, restart the app and read its log: on a web page the frame serves, which looks like
these settings, or over HTTPS with a token. [remote-control.md](remote-control.md).

## Home Assistant

*Settings > Home Assistant*, off unless you switch it on. The frame connects to your MQTT broker and
appears in Home Assistant with its albums to pick from, buttons and a few numbers:
[remote-control.md](remote-control.md#home-assistant). A broker's self-made certificate can be looked at and
[trusted](remote-control.md#encryption).

## Files

**iOS:** in `/var/mobile/Library/ImmichFrame/`

| | |
|---|---|
| `config.json` | everything in Settings |
| `state.json` | per source: last check, error, share, place in the album |
| `seen.json` | per source: photos shown in this round |
| `albums.json` | per source: the albums its server offers, and which photos are in each |
| `cache/<source>/<width>x<height>/<photo>.jpg` | the photos |
| `app.log` | checks and errors |
| `pause-until` | while staying away: the time it ends (seconds since 1970), or `until switched back on` |
| `remote.json` | the remote control: on or off, its user name, token, key and certificate |
| `mqtt.json` | Home Assistant: on or off, the broker, its password and the certificate you accepted |

**Android:** the same files, but `pause-until`, in the app's private folder, which Android does not back up.
