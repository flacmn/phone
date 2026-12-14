# Receiving albums from desktop flacmn

The phone side of **Send to phone** (`spcmn/plans/flacmn-mobile.md`, "Later: sync from desktop flacmn"). Desktop flacmn
serves the albums its user picked on the home network; the phone finds it, pairs once with a code shown on the
computer, and copies the albums into On My iPhone › flacmn › From flacmn, which its library reads like any folder.
The phone only reads from the computer; the computer never writes to the phone.

Phone code: `lib/sync/receive.dart` (the client), `lib/app/receiver.dart` and `ReceiveScreen` (Settings ›
Receive from a computer), `ChooseAlbumsScreen` (its Choose albums), `Computers.swift` (Bonjour). If the desktop side needs a change here, change this file and
the client together.

## Finding the computer

- Bonjour service type **`_flacmn._tcp`**, domain `local.`, advertised while Send to phone is open (or always, if
  the desktop prefers).
- TXT record: `id` = a stable id for this computer (kept across launches, so the phone remembers its pairing), and
  `name` = what the phone shows (e.g. "flacmn on Sam's MacBook Air").
- The phone uses the first IPv4 address it resolves, plain HTTP on the advertised port. (iOS allows plain HTTP on the
  local network: `NSAllowsLocalNetworking`.)

### When Bonjour can't find it: typing the address

Some networks (a university's or an office's Wi-Fi) stop devices finding or reaching each other. The computer shows
its address under the code ("Not listed on the phone? Its address is 130.63.220.149:55324."), and the phone's
Receive screen has **Type an address…**, which takes `host:port` (an IPv4 address or a name such as
`sams-mac.local`; `http://` in front or `/` behind are ignored). From there it is the same protocol: pair with the
code, then the token.

- A computer added this way is kept (Application Support/computers.json) and listed again next time, with the port
  it last answered on; a × forgets it. One that Bonjour also finds is listed once.
- The computer keeps its phone-link port across launches (desktop flacmn stores it with its pairings and reuses
  it when free, from 2026-10-20), so a remembered address keeps working. If that port is taken it picks another
  and shows the new address; type it again, no new code needed: the pairing is kept by host (`addr:<host>`), and
  the token is good on any port.
- When it can't be reached the phone says so plainly and suggests the iPhone's Personal Hotspot or home Wi-Fi.

## Pairing

The computer shows a short numeric code (6 digits) while it's waiting to pair.

`POST /phone/pair`, JSON body `{"code": "123456", "device": "Sam's iPhone"}` (since 2026-12-04 also `platform` and
`plays`: "What the phone plays", below)
- 200 `{"token": "<opaque string>", "id": "<the computer's id>", "name": "<its name>"}`: the phone keeps the
  token per computer `id` and sends it from then on as `Authorization: Bearer <token>`. `id` and `name` are the
  same as the Bonjour TXT record's (added 2026-10-20; older computers send only `token`), so a computer added by
  typing its address shows its name and shares its pairing with the same computer found over Bonjour.
- 401 or 403: wrong code.

Any later request with a missing or revoked token gets **401**; the phone then forgets the token and asks for a new
code.

## The albums on offer

`GET /phone/albums` (with the token)

```json
{"albums": [
  {"id": "a1", "artist": "Nina Simone", "title": "Pastel Blues", "dir": "Nina Simone/Pastel Blues",
   "files": [{"path": "01 - Be My Husband.flac", "size": 23512345},
             {"path": "cover.jpg", "size": 345678}]}
]}
```

The phone asks for this list when it connects, again when the owner pulls down or taps Look again on the Receive
screen, and again just before it starts copying, so albums picked on the computer after the phone connected are
included.

- `id`: any string, unique among the albums offered now.
- `dir`: where the album goes on the phone, relative to From flacmn, with `/` separators (normally Artist/Album).
- `files[].path`: relative to the album's folder, `/` separators; may include a disc subfolder ("CD1/01 - x.flac").
  Include the cover image and anything else the album folder should have.
- `files[].size`: exact bytes; the phone uses it to check a file arrived whole and to skip files it already has.
- The phone **refuses** any `dir` or `path` that is absolute, contains `..` or `\`, or has a part starting with `.`.

- `files[].sha256` (since 2026-12-04, optional): the file's SHA-256, lowercase hex, of exactly the bytes
  `/phone/file` sends (for a converted copy, of the converted file). See "Checking each file".
- `preparing` (since 2026-12-04, optional, top level): `true` while the computer is still getting albums ready
  (converting them); the phone asks again in a few seconds. See "Choosing albums on the phone".

Desktop flacmn can send an album as it is or converted to save space: FLAC 16/44.1, ALAC 16/44.1 (.m4a), AAC 256
or 128 (.m4a), MP3 320 or 192 (.mp3), each with its own `dir` (e.g. "Artist/Album (AAC 256)"), so two formats of one
album don't mix in a folder. The phone reads all of them: ALAC shows as Lossless, AAC and MP3 as Lossy with their
bitrate.

## The files

`GET /phone/file?album=<id>&path=<files[].path, URL-encoded>` (with the token)
- 200 with the file's bytes (any content type). The phone writes to a hidden `.<name>.part` file and renames it once
  `size` bytes have arrived; a short file is kept as `.part` and resumed next time (Range, below).
- 404 for an id or path that isn't on offer. The computer should only serve files it listed.
- 410 for an album taken back by Stop on the computer (added 2026-12-13): the phone drops that album quietly and goes
  on with the next; the computer lists its folder in `remove`, so the part that came is deleted at the sync after.
  Albums are offered in the order they were sent, and the phone copies them one at a time in that order.

Files are fetched up to three at a time, in the listed order. A file the phone already has at the listed size is skipped, so
sending the same album again copies only what's missing. A cut-off file is resumed with a Range request (below).

### Copies sent as they're made (flacmn deck, added 2026-11-10)

flacmn deck's `/phone/info` may list `format`s beyond desktop's: `cd`, `aac256`, `aac128` (made whole, then sent like
any file) and, since 2026-11-10, `aac256-adts` and `aac128-adts`. With `&format=cd` or an ADTS format the deck sends the
copy chunked (no `Content-Length`) while ffmpeg makes it: a FLAC copy's header has the song's length from the first
byte; an ADTS copy starts with an ID3 tag whose `iTunSMPB` comment gives the encoder's priming (1024 frames) and the
exact length. A copy that fails part way ends without the last chunk. A Range request waits for the kept copy and is
answered with 206. The phone asks for `aacNNN-adts` only when the deck lists it (`StreamQuality.asked`), else the
.m4a, and starts an ADTS copy once its tag and 128 KiB of audio are in (`aacStartBytes`). The deck's side and its
measurements: the flacmn-pi repo's docs/phone-streaming.md, "Sending copies as they're made".

## Checking each file (added 2026-12-04)

From the feature audit of 2026-12-04 (flacmn-lab `docs/feature-audit-2026-12-04.md`; owner: "fix all P0 and P1"): a
size alone doesn't catch a file damaged on the way, or one changed in place on the computer at the same size (FLAC
tags edited into the file's padding).

- The computer lists `sha256` per file, worked out once and kept by the file's signature (path, size, modification
  time; desktop's `libmn/filehash.py`, the cache folder's `sha256.json`). It serves a file only while it's unchanged
  since it was listed (size and modification time), else 404, as for a changed size.
- The phone hashes a file as it's written (a resumed `.part` is read once for the bytes already there), and renames
  it only when the hash matches. On a mismatch it deletes the `.part` and fetches the file again from the start,
  once; a second mismatch stops the copy with "<file> arrived damaged twice. Receive again to retry." and nothing is
  left under the file's name.
- Each hash received is kept beside the album's files in a hidden `.flacmn-sha256.json` (`{"path": "sha256"}`). A
  file already on the phone at the listed size is skipped only when its kept hash is the one listed now, so a file
  changed in place on the computer is fetched again. Files received before hashes (or from a computer or deck that
  sends none) have no kept hash: they're taken at their size and not read again to hash them.
- Without `sha256` (an older computer, flacmn deck) the phone checks the size only, as before. flacmn deck may add
  `sha256` the same way; for its copies made on the fly (`format=`), no size or hash is known in advance.

Copy to a folder on the desktop checks each copy the same way before giving it its name (desktop's `sendout.py`).

## What the phone plays (added 2026-12-04)

An iPhone has no decoder for Ogg Vorbis or Opus (nor Monkey's Audio or WavPack); Android's player plays Vorbis and
Opus. The phone says what it is and plays with its pairing and with every `POST /phone/have`:

```json
{"code": "123456", "device": "Sam's iPhone", "platform": "ios", "plays": ["flac", "alac", "aac", "mp3", "wav", "aiff"]}
```

`plays` is a list of codec names: `flac`, `alac`, `aac`, `mp3`, `wav`, `aiff`, `vorbis`, `opus`, `ape`, `wavpack`.
The computer keeps it per phone (desktop's `phones.json`) and converts what not every paired phone plays: `.ogg` and
`.opus` to AAC 256 (lossy to lossy only for these two: the least a lossy source goes down to), `.ape` and `.wv` to
FLAC 16/44.1, whatever size was chosen; Send's estimate counts the converted size. A phone that hasn't said (every
phone before 2026-12-04, all iPhones) counts as an iPhone, so nothing changes for it. When what a phone plays changes
what's converted, the computer gets the albums on the phone ready again. Older computers and the deck ignore both
keys.

## Choosing albums on the phone (added 2026-12-04)

Before this the phone received whatever the computer offered. Now Receive, connected to a computer, has **Choose
albums**: the computer's library, and Get for those picked, which puts them on the computer's On my phone as if picked
there and copies them.

`GET /phone/library?offset=0&limit=500` (with the token): the library's albums, A to Z by artist then title, a page
at a time (500 at most; 3,000 albums are six pages of about 80 kB each).

```json
{"albums": [{"id": "3f9c0a1b2c4d", "title": "Pastel Blues", "artist": "Nina Simone", "year": "1965",
             "quality": "lossless", "size": 312456789, "cover": "/phone/cover?id=3f9c0a1b2c4d", "on_phone": true}],
 "total": 3000, "offset": 0}
```

- `id`: stable for the album's folder, not the folder itself.
- `quality`: `hires`, `lossless` or `lossy` (the words the phone shows: Hi-res, Lossless, Compressed); `mixed: true`
  for lossless and lossy songs in one album.
- `size`: about how many bytes it takes on the phone at the size the computer would send it (Medium: FLAC 16/44.1 for
  lossless, lossy as it is, Ogg/Opus as AAC 256 for a phone that doesn't play them), from the computer's index alone.
- `cover`: present when it has one: a path for `GET` (with the token) answering a small JPEG (128 px).
- `on_phone`: on the computer's On my phone already (sent, or being got ready).

`POST /phone/want` (with the token) `{"albums": ["3f9c0a1b2c4d", ...]}`: those albums join On my phone at the size
the computer starts on (Medium, per album by its own quality check, as Send Music › Phone would choose them; one on the
phone already keeps its format), and the computer starts getting them ready. Answer:
`{"added": 1, "albums": [{"id": "3f9c0a1b2c4d", "format": "flac16"}]}`. Unknown ids are left out.

The phone then asks `GET /phone/albums` every 3 s while it says `preparing` (up to 30 min), then receives as usual.
Only while paired and the computer answers (Receive connected to it). A computer without these answers 404: the phone
says "<computer> needs updating for this". flacmn deck doesn't offer them (it has its own way to download an album).

## Labels: where an album came from, and what its check found (added 2026-10-30)

An album in `GET /phone/albums` may carry two more objects. Both are optional; an older computer sends neither.

```json
{"id": "a1", "...": "...",
 "origin": {"source": "vinyl", "label": "Vinyl", "how": "recorded with flacmn", "date": "2026-10-30"},
 "verdict": {"verdict": "lossless", "hires": true, "detail": "genuine hi-res: full spectrum"}}
```

- `origin`: the source label (spcmn `plans/digitizing.md`, "The source label"), only when it's earned: `source` is
  `cd` (flacmn's own rip, or another ripper's log whose CRCs match the audio), `vinyl`, `tape` or `minidisc`
  (recorded with flacmn). `label` is the word to show, `how` how it's known.
- `verdict`: what Check quality found, when it found something: `lossless` (with `hires`: hi-res that's been checked,
  not just a sample rate), `lossy_source` (lossless files carrying a lossy file's audio), `upsampled`, `padded`
  (24-bit files carrying 16 bits). With `upsampled`, `cutoff_hz` (since 2026-11-30, optional): where the sound stops
  as the check measured it; under 26800 it was a CD (a CD upsampled to 24/96 measures about 25.6 kHz, a 48 kHz source
  about 28), above it "a lower resolution". desktop flacmn and flacmn deck both send it.

The phone shows the quality word (Hi-res, Lossless, Compressed), the label beside it, and what the check found as a
note ("upscaled from a CD" or "upscaled from a lower resolution", "16-bit audio", "made from an MP3"; checked real hi-res has no note, owner
2026-11-30); lossy files, or a lossy source, show Compressed whatever the label (`lib/library/labels.dart`).
A received album keeps them in a hidden `.flacmn.json` in its folder, written again whenever the album is offered,
so a check made on the computer later reaches the phone.

`colour` (added 2026-11-02), also optional: `"#rrggbb"`, the colour the owner chose for the album on the computer
(desktop flacmn, the swatches under its cover), sent only when one was chosen. The phone washes the album's band and
page in it, and uses it for its scope, over the colour it picks from the cover itself (`albumTrace` in labels.dart);
it's kept in the same `.flacmn.json`, so choosing the cover's colour again on the computer takes it off at the next
sync. flacmn deck sends the same two objects with its albums.

## Custom tags (added 2026-12-09)

The owner makes categories in desktop flacmn's Settings › Custom tags (a name and its choices: "BPM" with "Under 90",
"90-120", "Over 120") and picks one choice per album in its Edit tags, which writes it to the songs as a tag of that
name (Vorbis comment, ID3 TXXX, an MP4 freeform atom). Nothing is measured. `GET /phone/albums` carries both:

```json
{"albums": [{"id": "a1", "...": "...", "custom": {"BPM": "90-120", "MOOD": "Calm"}}],
 "custom_tags": [{"name": "BPM", "key": "BPM", "options": ["Under 90", "90-120", "Over 120"]},
                 {"name": "Mood", "key": "MOOD", "options": ["Calm", "Bright"]}]}
```

- `custom_tags`: every category, in the order made; `key` is the tag's name in the files (the name in capitals).
  Sent as `[]` when there are none, so the phone drops categories removed on the computer; an older computer sends
  no key, and the phone keeps what it had.
- `custom`: an album's choices by key, read from its first song; left out when it has none.

The phone keeps the categories in `custom-tags.json` in Application Support and a received album's choices in its
`.flacmn.json` (labels.dart), written again each time the computer is asked, so a choice changed on the computer
reaches the phone without the album being sent again. Settings › Custom tags › Show in Albums (off until switched
on) adds each category to Albums' row of views, listing albums by its choices ("Not set" last). Only albums received
from the computer carry them; flacmn deck doesn't send them yet.

## The listening matrix (Connections, back 2026-10-30)

`GET /phone/matrix` (with the token) answers desktop flacmn's listening matrix (its Connections tab, flacmn-desktop
`libmn/matrix.py`) as the gzipped JSON it keeps, with an `ETag`; the phone sends `If-None-Match` and gets **304** when
it hasn't changed, **404** before one is built. The phone asks after each sync, keeps the last one
(Application Support/matrix.json.gz) and shows an album's nearest albums at the foot of its page
(`lib/library/connections.dart`). When the desktop has the credit embeddings, the file has `near` (each album's
nearest albums by them: `album`, `to`, `score` 0 to 100), which comes first. Design: spcmn `plans/connections.md`.

## Keeping the phone in step (added 2026-10-22)

From the owner's answers to the usability audit (spcmn `plans/usability-audit-questions.md`, 9–21). Older computers
don't have these: a 404 means "not supported", and the phone carries on as before.

**On my phone.** The computer keeps a list of the albums it has put on the phone ("On my phone"), not just the last
send. `GET /phone/albums` offers every album on it, and also says what to take off:

```json
{"albums": [...], "remove": ["Nina Simone/Pastel Blues (AAC 256)"]}
```

- `remove`: folders under From flacmn the owner took off the phone on the computer, or an older format of an album
  sent again in another one. The phone deletes each (the same checks as `dir`: never outside From flacmn), then
  reports what it has.
- An album sent again in another format has a new `dir`; its old `dir` is in `remove`, so one album never shows twice.
- A file changed on the computer (tags fixed) is offered at its new size, so the phone fetches it again.

`POST /phone/have` (with the token), after each receive and each removal:

```json
{"albums": [{"dir": "Nina Simone/Pastel Blues", "size": 312456789}], "platform": "ios", "plays": ["flac", "..."]}
```

What From flacmn holds, whole albums only (`size` is the bytes the phone has of it). The computer shows which albums
are on the phone, and stops listing in `remove` folders the phone no longer has. Answer: `{"ok": true}`.

`"removed": ["Nina Simone/Pastel Blues"]` may come with it: albums the owner took off on the phone (Settings ›
Storage). The computer takes them off On my phone too, so they aren't sent again. The phone keeps sending these for
30 days, so every computer it syncs with hears.

**Resuming.** `GET /phone/file` answers a `Range: bytes=<n>-` header with **206** and the rest of the file
(`Content-Range: bytes n-last/size`). The phone keeps a cut-off `.part` file and asks for the rest, rather than
starting again. It fetches up to three files at once.

**In the background (iPhone, 2026-12-04).** On an iPhone the phone hands every file still to come to iOS's
background downloader before it copies, so the copy carries on with flacmn in the background or closed and the
phone locked; iOS wakes the app when files arrive, and the app checks each one's SHA-256 and renames it as before.
iOS resumes a file cut off mid-way by itself only from a sender whose answers carry the file's version, so every
`/phone/file` answer (200, 206 and 416) has a strong **`ETag`** (desktop: the file's SHA-256 in quotes; a Deck:
`"<size>-<mtime ns>"`), **`Last-Modified`** and `Accept-Ranges: bytes`, and a `Range` sent with an **`If-Range`**
that matches neither gets the whole file (200). A sender without them still works: the file starts again from its
`.part` the next time.

**Plays.** `POST /phone/plays` (with the token): the songs from From flacmn played since the last report, as
`history.json` has them (`at`: seconds since 1970):

```json
{"plays": [{"dir": "Nina Simone/Pastel Blues", "path": "01 - Be My Husband.flac", "at": 1792000000}]}
```

The computer keeps them against its own files (Most listened), ignoring any
it already has. Answer: `{"added": 1}`. The phone remembers, per computer, the newest `at` it has reported.

**Playlists, both ways.** `GET /phone/playlists` (with the token):

```json
{"playlists": [{"id": "3f9c0a1b", "name": "Late night", "updated": 1792000000,
                "tracks": [{"dir": "Nina Simone/Pastel Blues", "path": "01 - Be My Husband.flac"}]}]}
```

The computer's playlists, each with the songs that are on the phone (songs not sent are left out of `tracks`, and kept
on the computer). `updated`: seconds since 1970, when it last changed.

`PUT /phone/playlists` (with the token), same shape: the phone's playlists that have songs from From flacmn, plus
`{"id": ..., "deleted": true, "updated": ...}` for a synced playlist deleted on the phone. For each:
- no `id`: a playlist made on the phone; the computer makes it and gives it an id;
- `updated` newer than the computer's: the phone's name and order win. Songs the computer has that aren't on the
  phone stay, each after the song it followed;
- `deleted`, and newer than the computer's last change: the computer deletes it too;
- otherwise the computer's version stands.

Answer: the computer's playlists after the merge, as `GET /phone/playlists` gives them; the phone replaces its synced
playlists with these (keeping each id, so the next sync matches them up). Playlists with only the phone's own songs
(none from From flacmn) stay on the phone.

**Liked songs** (2026-11-25) is the playlist with the id `liked`, named "Liked songs", on both sides: always there
(the computer lists it even before anything is liked, with `updated` 0), first in the list, never renamed or deleted
(a `deleted` or a new name for it is ignored), newest liked first (no reordering). The phone has one, sent with
`"id": "liked"` to every computer it syncs with. It is merged **song by song**, not by the newer list: both sides keep
each like and unlike with its time, and send them as `marks`:

```json
{"id": "liked", "name": "Liked songs", "updated": 1792000300,
 "tracks": [{"dir": "Nina Simone/Pastel Blues", "path": "02.flac"}],
 "marks": [{"dir": "Nina Simone/Pastel Blues", "path": "02.flac", "liked": true, "at": 1792000300},
           {"dir": "Nina Simone/Pastel Blues", "path": "01.flac", "liked": false, "at": 1792000200}]}
```

For each song the later mark wins (a song in `tracks` with no mark counts as liked long ago; a tie goes to the list
changed last), so songs liked on both sides between two syncs are all kept and an unlike sticks. The computer's
answer is the merged result, with the marks of the songs on the phone; the phone takes it for every song the
computer knows (in its `tracks` or `marks`) and keeps the rest (its own songs, another computer's) as they are.
Unlikes are forgotten after 180 days.

The phone runs a sync after each receive: `have`, then `plays`, then `PUT /phone/playlists`.

## Players: flacmn deck and flacmn server (added 2026-11-26)

flacmn deck, and the same service on an always-on computer (flacmn server, flacmn-pi docs/server.md; Bonjour TXT
`kind=server`, `/phone/info` `kind`), answer `POST /phone/plays` and `GET`/`PUT /phone/playlists` as above for the
songs they stream: `dir` and `path` as `/phone/albums` gives them. The phone sends them after reading a player's
albums (`Receiver.syncPlayer`), the songs found under that player's stream cache, marked per player as
`stream:<id>` in synced.json and the playlists' `computer`. They also answer `GET /phone/phones` (the phones paired:
`id`, `device`, `paired`, `you`), `DELETE /phone/phones?id=` (unpair a lost phone) and `DELETE /phone/pair`
(this phone, as it forgets the player). `/phone/info`'s `away` may carry `tailnet`: the player's Tailscale name and
addresses, tried after `public` and `ipv6` on the away port with the pinned certificate.

## Not covered yet

- Copying in the background: iOS pauses the app when it's closed or the phone locks, so the phone keeps its screen on
  while copying and asks the owner to keep the screen open. Background `URLSession` downloads need the native side
  (`Player.swift`'s plugin), to be built on a Mac.
