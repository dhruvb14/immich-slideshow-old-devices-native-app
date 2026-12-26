# Remote control

Three ways to see what a frame shows and change it, the same on iPad and Android. Each has its
own switch in Settings (the first two share one) and is **off unless you switch it on**; while
it is off nothing listens, connects or runs.

- **[Web page](#web-page)**: the frame's settings in the browser of a computer or a phone.
- **[HTTPS](#https)**: a script, or any program that can send a web request, asks the frame.
- **[Home Assistant](#home-assistant)**: the frame connects to your MQTT broker and appears
  in Home Assistant by itself.

## Web page

Switch it on [as below](#switch-it-on), then open the **address** in a browser: Settings as on
the frame itself, with buttons to page, pause and restart. The frame serves the page itself,
nothing comes from the internet, and it knows whether it is an iPad or an Android tablet.

- **The browser warns** the first time, as the frame [vouches for itself](#encrypted-with-the-frames-own-key).
  Choose to continue: under *Advanced* in Chrome, under *Show Details* in Safari.
- **User name** is `photoframe`, or what you set in *Settings > Remote control*. No other is let in.
  **Password** is the token. It is an ordinary login form, so a password manager can fill it in.
- The browser keeps the login until you log out or close the tab. It is no cookie, and the frame
  answers no other web page, so a page you visit cannot use it.
- **Only on the frame itself**, as they could lock you out: opening another app, letting the frame
  stay away, and the remote control's own switch, user name and token. Android's *Be the home
  screen* can be switched on and off; which home screen it uses is picked on the tablet.

## HTTPS

> [!WARNING]
> **For the home network only. Never forward its port to the internet**, neither in the
> router nor through a proxy or tunnel. Whoever has the token can change every setting of
> the frame and read the addresses of your photo servers.

### Switch it on

**Settings > Remote control > Control over the network.** The first time the frame makes
its key, which takes a moment. Then it shows:

| | |
|---|---|
| **Address** | such as `https://192.0.2.10:8181`. The port is always 8181. Reserve the address in your router, so that it stays |
| **User name** | for the [web page](#web-page); programs need only the token |
| **Token** | the password for all of this, made on the device. **New token...** replaces it, and the old one no longer works |
| **Key of this device** | how a program recognizes this frame, see below |

It is there while the app is on screen. **iOS** lets no app run in the background, so after
Home it is away until the frame comes back.

Switching it off closes the port at once. Token and key stay for the next time.

### Encrypted, with the frame's own key

There is no unencrypted way in: only HTTPS, TLS 1.2 or newer. Each frame makes its own key
and certificate, which stay in the app's private files. No authority vouches for that
certificate, it is *self-signed*. So a browser warns, and a program that is only told to
ignore the certificate (`curl -k`) is encrypted but cannot tell whether it talks to the
frame, or to something in between that then learns the token.

**Pin the key**: tell the program which one to expect. It is the text beginning with
`sha256//` in Settings, in the form curl takes. To not have to type it, fetch it once and
compare it with the screen:

```bash
openssl s_client -connect 192.0.2.10:8181 < /dev/null 2> /dev/null | openssl x509 -pubkey -noout |
  openssl pkey -pubin -outform der | openssl dgst -sha256 -binary | base64
```

The key stays the same over updates and restarts. Removing the app takes it along.

### Use it

```bash
FRAME=https://192.0.2.10:8181
TOKEN=xxxx-xxxx-xxxx-xxxx-xxxx-xxxx-xxxx
PIN=sha256//AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
frame() { curl -sk --pinnedpubkey "$PIN" -H "Authorization: Bearer $TOKEN" "$@"; }

frame $FRAME/api/state
frame -X POST $FRAME/api/next
frame -X POST $FRAME/api/show -d '{"album": "Everyone"}'
frame -X POST $FRAME/api/settings -d '{"seconds": 30, "night": true}'
```

`-k` goes with the pin: the certificate is not checked, but the key is, and with another
one curl sends nothing.

| | | |
|---|---|---|
| `GET` | `/api/state` | [what it is doing](#state) |
| `GET` | `/api/settings` | [all settings](#settings) |
| `POST` | `/api/settings` | changes those you send |
| `POST` | `/api/next`, `/api/previous` | another photo, [one after the other](#several-presses) |
| `POST` | `/api/pause`, `/api/resume` | stay on this photo, go on |
| `POST` | `/api/show` | another album or mix for now, by name or id: `{"album": "Everyone"}`; `{"album": null}` for the default |
| `POST` | `/api/check` | look for new photos now |
| `POST` | `/api/purge` | switch a source off and remove its photos: `{"source": "its id"}` |
| `POST` | `/api/home` | Android: be the home screen or not, `{"on": false}`; refused with 409 on an iPad |
| `POST` | `/api/restart` | restart the app, not the device; refused while the frame stays away, as nothing would open it again |
| `GET`, `POST` | `/api/mqtt` | the settings for [Home Assistant](#home-assistant), as below |
| `GET` | `/api/log` | `app.log` as text, the last 512 KB |

`GET` only reads, `POST` changes. What worked answers with `{"ok": true}`, or what was asked
for. What did not says why: `{"error": "there are no photos yet"}`.

| | |
|---|---|
| 400 | something is wrong with the request, and nothing was changed |
| 401 | the token is missing, or it or the user name is wrong; a wrong one is answered after 2 seconds |
| 403 | it came from another web page than the frame's own |
| 404, 405 | there is no such path; it needs the other method |
| 409 | not possible now, such as `next` while the screen is black for the night |
| 413, 431 | more than 64 KB, or 8 KB of headers |
| 503 | the frame was busy for 5 seconds; it was not done |

**Restart** is refused with 409 when the app could not open itself again: on Android 10 and
newer unless it is [the home screen](features.md#staying-on-screen), on an iPad without the
background job, or when it was told to stay away for 30 minutes.

#### Several presses

`photo` is `null` until the first one is on screen, also for a moment after a change of album.
`next` and `previous` answer at once; the photo in `state` changes when the new one is ready,
on an old device up to a second later. A press while another photo is still coming in waits
until its crossfade is over. Presses add up: `next`, `next` and `previous` end one photo
further. More than 10 waiting are refused with 409. A tap or swipe on the screen does not
wait: during a crossfade it does nothing.

#### State

```json
{
  "version": "1.2.0",
  "system": "iOS 9.3.5",
  "home": null,
  "started": "2026-12-24T18:00:00Z",
  "uptime": 5400,
  "ended": {"why": "hang", "at": "2026-12-24T17:58:55Z", "detail": null},
  "onScreen": true,
  "paused": false,
  "night": false,
  "photo": {"id": "0b1c2d3e", "source": "s1"},
  "showing": {"id": "m1", "name": "Everyone", "default": true},
  "albums": [{"id": "all", "name": "All albums"}, {"id": "s1", "name": "Family"}, {"id": "m1", "name": "Everyone"}],
  "checking": false,
  "storage": {"used": 734003200, "limit": 5000000000, "streaming": false},
  "sources": [{"id": "s1", "name": "Family", "enabled": true, "photos": 1200, "listed": 1200,
               "checked": "2026-12-24T19:15:00Z", "error": null, "offline": false}]
}
```

- `started`, `uptime`: of the app, not the device; in seconds.
- `ended`: why and when the app ended the time before, as far as the system tells: `crash`,
  `hang`, `memory` (the system needed it), `reboot`, `remote` (asked to here), `user`,
  `system` or `unknown`. **Android** knows most from version 11 on. **iOS** knows from the
  background job and its own crash reports.
- `home`: Android only, `{"on": true, "picked": true, "other": "Launcher"}`: whether the app offers
  itself as the home screen, whether it is the one picked in Android, and which one opens without it.
- `night`: the screen is black. `onScreen`: the frame is what the device shows.
- `albums`: what `show` accepts.
- `albums` of a source: what its server offers, if it says so: `{"id": "s1/5f0c...", "name": "Dogs",
  "enabled": true, "photos": 117, "failed": false}`. `enabled`: on this frame; `failed`: the server
  could not load it just now, and the frame keeps the photos it has. These ids work in `show` and `mixes`, too.
- `storage` in bytes; `streaming`: the albums do not fit and are
  [streamed ahead](features.md#storage-limit-and-streaming-ahead).
- `sources`: `photos` are on the device, `listed` is what the server has. `checked` is the last
  check that worked, `error` what went wrong since.

What is not known is `null`.

#### Settings

```json
{
  "sources": [{"id": "s1", "name": "Family", "url": "https://photos.example.com/", "enabled": true}],
  "mixes": [{"id": "m1", "name": "Everyone", "sources": ["s1"]}],
  "show": "m1",
  "seconds": 10,
  "fade": 1,
  "shuffle": true,
  "syncMinutes": 15,
  "limitMB": 0,
  "night": false,
  "nightStart": 1320,
  "nightEnd": 420,
  "offlineBanner": true,
  "offlineMinutes": 15
}
```

The same as `config.json`. Send only what is to change; the answer has all of them. If one is
wrong, none is changed.

- `sources` and `mixes` are whole lists: read them, change them, send them back. A source that is
  missing from the list you send is removed, with its photos. Keep the `id` of those that stay;
  leave it out for a new one.
- A new `url` for a source means other photos, so it gets a new `id`.
- `"albumsOff": ["5f0c..."]` in a source: the albums of its server that this frame leaves out, by the
  part of their id after the `/`. It is missing when there are none.
- `show` is the default, by name or id, or `all`.
- `nightStart` and `nightEnd` are minutes after midnight: 1320 is 22:00.
- `limitMB`: 0 is automatic.

The switch for this remote control, its user name and its token are not in here: none can be read or
changed over the network.

#### Home Assistant's settings

`/api/mqtt` has them apart, as `{"on": true, "host": "192.0.2.20", "port": 1883, "user": "frame",
"passwordSet": true, "tls": false, "prefix": "homeassistant", "name": "Hall", "id": "0123456789abcdef",
"status": "Connected", "accepted": null, "certificate": null}`. Send those to change, and `"password"`:

```bash
frame -X POST $FRAME/api/mqtt -d '{"on": true, "host": "192.0.2.20", "user": "frame", "password": "..."}'
```

The password is never given out. When you give another `host` or `port`, or switch `tls` off, send it
along again: the frame forgets it rather than show it to another broker. `id`, `status` and `certificate`
cannot be changed.

`certificate` is the one the broker showed last, once `tls` is on:

```json
{"fingerprint": "0123456789abcdef...", "subject": "Mosquitto, Example", "issuer": "Mosquitto, Example",
 "own": true, "names": ["192.0.2.20"], "more": 0, "from": "2020-01-01T12:00:00Z",
 "until": "2049-12-31T12:00:00Z", "forHost": true, "trusted": null}
```

`own`: nobody else vouches for it. `more`: how many names are left out after 20. `forHost`: it is for the
address you entered. What the frame cannot read is `null`. `trusted` is `"system"`, `"accepted"`, or `null`:
then the frame does not connect. To accept it, send its fingerprint, the SHA-256 of the whole
certificate, with or without colons, and the password; `null` forgets it:

```bash
frame -X POST $FRAME/api/mqtt -d '{"accepted": "01:23:45:...", "password": "..."}'
```

Without the password the frame forgets the old one, as with a new `host`.

### How it is protected

- Every request needs the token, in the `Authorization` header only. It has 138 random bits.
- Requests from web pages other than the frame's own are refused, so no page you visit can use it.
- Wrong tokens are answered slowly, 8 connections at most are open, 4 for each address, and one that
  has not shown the right token makes room for the next. Whoever has the token is not
  held up by those who guess.
- A request has 5 seconds to arrive, including the encryption's beginning, so a stalled one does no harm.
- Only IPv4: with IPv6 many home devices can be reached from the internet.
- `app.log` has the host names of your servers. Their full addresses are only in the settings.
  Neither the token nor the key is ever logged.

## Home Assistant

The frame appears in Home Assistant as a device with these:

| | |
|---|---|
| Album | pick the album or mix to show for now |
| Playing | pause, and go on |
| Next photo, Previous photo | |
| Check for new photos | |
| Restart the app | only where the app [can open itself again](#use-it) |
| Version, Last check, Photos, Storage used | what is on the device, of all sources that are on |

When the frame is off or away they are *unavailable*.

### Set it up

1. In Home Assistant: a broker, such as the *Mosquitto broker* app, and the
   [MQTT integration](https://www.home-assistant.io/integrations/mqtt/). It has to be Home
   Assistant 2024.11 or newer. Make a user of its own for the frames.
2. On the frame: **Settings > Home Assistant > Broker and name...** Enter the broker's address, the user
   name and password, and a name such as *Hall*. An IP address is the safest: not every old device
   finds names ending in `.local`.
3. Switch on **Show in Home Assistant**. Below it the frame says *Connected*, or why not.

The device is then under Settings > Devices & services > MQTT. Switching it off on the frame removes it
from Home Assistant; if the broker is away just then, it stays as unavailable, and you can delete
it there.

### Encryption

> [!WARNING]
> **Without *Encrypted (TLS)* the password crosses your network readable**, as does all the rest. Then use
> a password that is used for nothing else.

With it, usually on port 8883, the frame wants TLS 1.2 or newer and a certificate that the device
trusts, for exactly the address you entered. An iPad needs the certificates from
[the README](../README.md#step-1-jailbreak-the-ipad) for most of today's public ones.

**A certificate you made yourself**, or one that has expired, is for another address or names none, is refused
at first, before the user name or password is sent. Then

1. open **Settings > Home Assistant > Broker and name... > Certificate...** It says who the certificate is for,
   who made it, until when it is valid, and its fingerprint.
2. Compare the fingerprint with the broker's own. On the broker:
   `openssl x509 -in server.crt -noout -fingerprint -sha256`
3. Tap **Trust this certificate**, or go back without.

Only exactly that certificate is trusted then. When the broker shows another one, such as after you renew it,
the frame refuses it, says that it *has changed*, and waits for you to look at the new one. Another address
or port forgets it, and so does **Stop trusting it** in the same place. There is no switch to accept
all certificates: then anybody in your network could pretend to be the broker and get the password.

### A separate network for the frames

The frame connects to the broker; nothing connects to the frame. Allow

- from the frame to the broker: TCP port 1883, or 8883 with encryption
- from the frame to your photo servers, as before

and nothing towards the frame, unless you also use [HTTPS](#https) (TCP port 8181). Home Assistant
itself does not have to reach the frame.

### Topics

`ID` is 16 digits and letters, made once on each frame.

| | | |
|---|---|---|
| `homeassistant/device/photoframe_ID/config` | kept | [describes the device](https://www.home-assistant.io/integrations/mqtt/#mqtt-discovery) to Home Assistant |
| `photoframe/ID/status` | kept | `online` or `offline`; the broker says `offline` when the frame is gone (last will) |
| `photoframe/ID/state` | kept | `{"album": "Everyone", "playing": "ON", "version": "1.2.0", "checked": "2026-12-24T19:15:00Z", "photos": 1200, "storage": 734}`; storage in MB |
| `photoframe/ID/set/album` | to the frame | one of the names |
| `photoframe/ID/set/playing` | to the frame | `ON`, `OFF` |
| `photoframe/ID/set/press` | to the frame | `next`, `previous`, `check`, `restart` |

- The state is sent when it changes: at once when somebody picked or paused something, else at
  most once a minute. Which photo is showing is not sent.
- A command that the broker kept (*retain*) is ignored, so that an old one is not repeated.
- The frame also listens to `homeassistant/status`, and tells everything again when Home Assistant
  starts.
- It sends a ping a minute, and connects again by itself, after 5 seconds at first and up to 5 to 6 minutes
  when the broker stays away.

**What the broker gets to see:** the names of your albums, mixes and the frame, the app's and the system's
version, and the numbers above. Never the addresses of your photo servers, not even their names: a source
that you gave no name is *Album 1* here. Neither the token nor anything about single photos.

## What it costs

Measured on an iPad 2 with iOS 9.3.5, and on a tablet with Android 14 Go:

| | iPad 2 | Android 14 Go |
|---|---|---|
| Memory of version 0.0.1, which had neither | 8.3 MB | |
| with HTTPS on | 8.7 MB, the same after 60 requests | no more after 60 requests |
| with Home Assistant too | 8.8 MB | |
| One request | answered in 0.09 to 0.19 s, about 50 ms of CPU | 0.04 to 0.19 s, about 17 ms of CPU |

Without requests HTTPS does nothing at all; Home Assistant sends one ping a minute.
