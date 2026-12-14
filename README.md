# flacmn™ (phone)

flacmn for iOS and Android: an ordinary music player for your own files. Artists, Albums, Playlists (with your albums
ranked by listening), Search and the Queue (swipe a song or album right to queue it, left to play it next), an XY oscilloscope while a
song plays, ReplayGain from the songs' tags (by album, by song or off), each album's and song's quality (Lossless, Hi-res, Lossy, and the format), and
albums received from desktop flacmn over Wi-Fi.

Built with Flutter. The audio engine, music folders and non-FLAC tags are native, in the local plugin
[packages/flacmn_audio](packages/flacmn_audio/) (iOS written; Android written on Media3, built but not yet run on a phone).

## Run it

Needs Flutter (`brew install --cask flutter`) and, for iOS, Xcode with an iOS simulator or an iPhone.

```bash
flutter test                 # library rules, scope maths, screens
flutter run                  # on a connected iPhone or a running simulator
```

On a simulator, `tools/test_music.sh` adds two small test albums, and `flutter test integration_test` plays them
through the real engine (the script's header gives the order). `integration_test/receive_test.dart` receives from desktop flacmn's
Send to phone (or `tools/desktop_link.py`, which serves one album in every format), with its code passed as
`--dart-define=FLACMN_CODE=…`.

The app icon is the flacmn mark's dot-matrix mn, paper on charcoal like desktop flacmn's; `tools/make_icons.py`
draws every iOS and Android size (adaptive icon included) and is where to change it.

## Layout

- `lib/library/`: the library, ported from flacmn deck's `library.py` (same rules, same test cases): FLAC headers
  (`flac.dart`), ReplayGain tags and the gain per song (`gain.dart`), album grouping, cache and sorting (`library.dart`), quality badges and labels (`rules.dart`).
- `lib/library/playlists.dart`: playlists and their file, and M3U8 in and out (2026-12-04, from the feature audit,
  owner: fix all P0 and P1): a playlist's … › Export, and Playlists › Import playlist, which finds each line's song by
  the end of its path, then by its `#EXTINF` artist and title.
- `lib/sync/receive.dart` and `lib/app/receiver.dart`: receiving albums from desktop flacmn
  ([docs/receive-from-desktop.md](docs/receive-from-desktop.md)); `lib/sync/sync.dart`: keeping the phone in step with
  it (removals, plays, playlists); `Computers.swift` finds the computer. Since 2026-12-04 each file is checked by its
  SHA-256 as it arrives (a damaged one fetched again once), the phone tells the computer what it plays (an iPhone
  gets Ogg Vorbis and Opus as AAC 256), and Receive › Choose albums lists the computer's library to pick from
  (`ChooseAlbumsScreen`).
- `lib/audio/scope.dart`: the oscilloscope's buffer and the XY maths, from the player's `scope.py`.
- `lib/app/`: the app's state, with the play queue (kept across launches) and playlists (`collection.dart`), the
  screens (`screens.dart`), the scope view and the theme.
- `packages/flacmn_audio/`: the native side. iOS: `Player.swift` (AVAudioEngine, gapless, lock screen, scope tap),
  `Folders.swift` (picked folders as bookmarks), `Meta.swift` (tags from MP3, AAC, ALAC, WAV, AIFF).

## Licence

Open code under the **Apache License 2.0** (see [LICENSE](LICENSE) and [NOTICE](NOTICE); owner, 2026-11-16; it was
specmn's own closed licence from 2026-11-03). The names **flacmn™**, flacmn deck™ and the mn mark (the app icon) are
specmn studio's trademarks, which the licence doesn't grant: a fork in a store takes its own name, icon and bundle ID
([TRADEMARKS.md](TRADEMARKS.md); spcmn repo, `plans/open-code-and-trademark.md`). No GPL code, which keeps the code
permissive and which the App Store rules out anyway: `test/licences_test.dart` reads the licence file of every package the app uses
and fails on a GPL or AGPL one. The third-party licences show in Settings › Licences. Partner credentials (a store's
app ID and secret) never go in this repo: release builds take them from CI secrets with `--dart-define`, built with
`--obfuscate --split-debug-info`.
