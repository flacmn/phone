# flacmn_audio

flacmn's native side, as a Flutter plugin inside the app (`packages/`). It is not published.

- **Playback:** a queue of local files played gaplessly, with lock-screen controls, and the decoded samples sent to
  Dart for the oscilloscope. iOS: `AVAudioEngine` (`ios/flacmn_audio/Sources/flacmn_audio/Player.swift`).
  Android: Media3 (written and builds, not yet run on a phone).
- **Folders:** the music folders the user picked in Files, kept as security-scoped bookmarks (`Folders.swift`).
- **Tags** from files that aren't FLAC (MP3, AAC, ALAC, WAV, AIFF), through the platform's reader (`Meta.swift`).
  FLAC headers are read in Dart (`lib/library/flac.dart` in the app).
- **Waveform:** a song decoded once into equal slices of loudness, for Now playing's scrubber (`Waveform.swift`).

The Dart API is `lib/flacmn_audio.dart`.
