# Third-party notices

flacmn (the phone app) is under the Apache License 2.0 (see LICENSE). It includes the parts below, each under its own
licence. The app also lists them with their full texts under Settings › Licences.

## Code

| Part | Version | Licence |
| --- | --- | --- |
| [Flutter SDK](https://flutter.dev) and the packages it brings (characters, collection, meta, vector_math, material_color_utilities and others) | 3.47 | BSD-3-Clause; material_color_utilities is Apache-2.0 |
| [crypto](https://pub.dev/packages/crypto) | 3.0.7 | BSD-3-Clause |
| [path](https://pub.dev/packages/path) | 1.9.1 | BSD-3-Clause |
| [path_provider](https://pub.dev/packages/path_provider), with path_provider_android, path_provider_foundation and path_provider_platform_interface | 2.1.6 | BSD-3-Clause |
| [vector_graphics](https://pub.dev/packages/vector_graphics), with vector_graphics_codec | 1.2.3 | BSD-3-Clause |
| [unorm_dart](https://pub.dev/packages/unorm_dart) | 0.3.3 | MIT |
| [AndroidX Media3](https://developer.android.com/media/media3) (ExoPlayer and Session), Android only | 1.8.0 | Apache-2.0 |

The Dart packages that the ones above rely on (ffi, jni, objective_c, plugin_platform_interface, platform, http and
their own small dependencies) are from the Dart and Flutter teams under BSD-3-Clause. The exact set and versions are in
`pubspec.lock`.

Build and test tools (flutter_lints, vector_graphics_compiler and the test packages) are not part of the app.

On iOS the app uses Apple's system frameworks (AVFoundation, Accelerate, CryptoKit and others), which are not
distributed with it.

## Fonts

| Font | Licence |
| --- | --- |
| [TeX Gyre Heros](https://www.gust.org.pl/projects/e-foundry/tex-gyre) 2.004 (regular and bold), by B. Jackowski and J. M. Nowacki | GUST Font License (`assets/fonts/GUST-FONT-LICENSE.txt`) |
| [IBM Plex Mono](https://github.com/IBM/plex) 2.3 (medium), copyright 2017 IBM Corp. | SIL Open Font License 1.1 (`assets/fonts/IBM-PLEX-OFL.txt`) |

## Trademarks

flacmn™, flacmn deck™ and the mn mark are trademarks of specmn studio. See TRADEMARKS.md.
