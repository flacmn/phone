# flacmn™ (phone)

flacmn for iOS and Android is a music player for the files on your phone. It shows each album's quality (Hi-res,
Lossless or Compressed, and the format), shows the song's waveform as the scrubber, and receives albums from desktop
flacmn over Wi-Fi.

It is built with Flutter. The audio engine, music folders and tag reading are native, in the local plugin
[packages/flacmn_audio](packages/flacmn_audio/): AVAudioEngine on iOS and Media3 on Android. The Android side is
written and builds, but has not been run on a phone yet.

## Install

Needs [Flutter](https://flutter.dev) and, for iOS, Xcode with a simulator or an iPhone.

```bash
flutter pub get
flutter run                       # on a connected phone or a running simulator
```

For a release build, `tools/build_release.sh ios` (or `apk`, `bundle`, `ipa`) keeps the Dart symbols apart so crash
traces can be read. To put an iOS build on a phone:

```bash
xcrun devicectl device install app --device <udid> build/ios/iphoneos/Runner.app
```

A free Apple developer account signs a build that stops opening after 7 days. TestFlight and the App Store need the
paid programme.

## Test

```bash
flutter analyze
flutter test                      # library rules, scope maths, queue, receiving, the screens
```

On a simulator, `tools/test_music.sh` adds two small test albums, and `flutter test integration_test` plays them
through the real engine (the script's header gives the order). `integration_test/receive_test.dart` receives from
desktop flacmn; `tools/desktop_link.py` stands in for it by serving one album in every format.

## Layout

- `lib/library/`: the library: FLAC headers, tags, ReplayGain, album grouping, the cache, quality rules, playlists.
- `lib/audio/`: the oscilloscope's buffer and the waveform.
- `lib/sync/`: receiving albums from desktop flacmn and keeping the phone in step with it
  ([docs/receive-from-desktop.md](docs/receive-from-desktop.md)), and streaming from flacmn deck.
- `lib/app/`: the app's state (the queue, playlists, plays), the theme, and the screens and widgets.
- `packages/flacmn_audio/`: the native side.
- `tools/`: release builds, icon drawing (`make_icons.py`), test music.

## Licence

The code is under the Apache License 2.0 (see [LICENSE](LICENSE) and [NOTICE](NOTICE)). The names **flacmn™**,
flacmn deck™ and the mn mark are specmn studio's trademarks, which the licence doesn't grant: a fork in a store takes
its own name, icon and bundle ID ([TRADEMARKS.md](TRADEMARKS.md)). Third-party parts and their licences are listed in
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) and shown in the app under Settings › Licences. There is no GPL code:
`test/licences_test.dart` fails on any GPL or AGPL package.
