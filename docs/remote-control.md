# Remote control

Lets other devices in your home network see what a frame shows and change it: a script,
or any program that can send a web request. The same on iPad and Android. **Off unless
you switch it on**; while it is off nothing listens and nothing runs.

> [!WARNING]
> **For the home network only. Never forward its port to the internet**, neither in the
> router nor through a proxy or tunnel. Whoever has the token can change every setting of
> the frame and read the addresses of your photo servers.

## Switch it on

**Settings > Remote control > Control over the network.** The first time the frame makes
its key, which takes a moment. Then it shows:

| | |
|---|---|
| **Address** | such as `https://192.0.2.10:8181`. The port is always 8181. Reserve the address in your router, so that it stays |
| **Token** | the password for all of this, made on the device. **New token...** replaces it, and the old one no longer works |
| **Key of this device** | how a program recognizes this frame, see below |

It is there while the app is on screen. **iOS** lets no app run in the background, so after
Home it is away until the frame comes back.

Switching it off closes the port at once. Token and key stay for the next time.

## Encrypted, with the frame's own key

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

## Use it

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
| `POST` | `/api/restart` | restart the app, not the device |
| `GET` | `/api/log` | `app.log` as text, the last 512 KB |

`GET` only reads, `POST` changes. What worked answers with `{"ok": true}`, or what was asked
for. What did not says why: `{"error": "there are no photos yet"}`.

| | |
|---|---|
| 400 | something is wrong with the request, and nothing was changed |
| 401 | the token is missing, or wrong; a wrong one is answered after 2 seconds |
| 403 | it came from a web page |
| 404, 405 | there is no such path; it needs the other method |
| 409 | not possible now, such as `next` while the screen is black for the night |
| 413, 431 | more than 64 KB, or 8 KB of headers |
| 503 | the frame was busy for 5 seconds; it was not done |

**Restart** is refused with 409 when the app could not open itself again: on Android 10 and
newer unless it is [the home screen](features.md#staying-on-screen), on an iPad without the
background job, or when it was told to stay away for 30 minutes.

### Several presses

`next` and `previous` answer at once; the photo in `state` changes when the new one is ready,
on an old device up to a second later. A press while another photo is still coming in waits
until its crossfade is over. Presses add up: `next`, `next` and `previous` end one photo
further. More than 10 waiting are refused with 409. A tap or swipe on the screen does not
wait: during a crossfade it does nothing.

### State

```json
{
  "version": "1.2.0",
  "system": "iOS 9.3.5",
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
- `night`: the screen is black. `onScreen`: the frame is what the device shows.
- `albums`: what `show` accepts.
- `storage` in bytes; `streaming`: the albums do not fit and are
  [streamed ahead](features.md#storage-limit-and-streaming-ahead).
- `sources`: `photos` are on the device, `listed` is what the server has. `checked` is the last
  check that worked, `error` what went wrong since.

What is not known is `null`.

### Settings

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
- `show` is the default, by name or id, or `all`.
- `nightStart` and `nightEnd` are minutes after midnight: 1320 is 22:00.
- `limitMB`: 0 is automatic.

The switch for the remote control and its token are not in here: neither can be read or
changed over the network.

## How it is protected

- Every request needs the token, in the `Authorization` header only. It has 138 random bits.
- Requests from web pages are refused, so no page you visit can use it.
- Wrong tokens are answered slowly, 8 connections at most are open, 4 for each address, and one that
  has not shown the right token makes room for the next. Whoever has the token is not
  held up by those who guess.
- A request has 5 seconds to arrive, including the encryption's beginning, so a stalled one does no harm.
- Only IPv4: with IPv6 many home devices can be reached from the internet.
- `app.log` has the host names of your servers. Their full addresses are only in the settings.
  Neither the token nor the key is ever logged.
