/// The screens: Home (with the most played albums), Artists, Albums A to Z, Album, Playlists (with your albums
/// ranked by listening), Search (your most listened albums until you type), Now playing with the scope, Up Next, Music
/// Folder and Receive. A bar at the
/// bottom shows what's playing everywhere but Now playing. Any song or album can be queued by swiping it right, or
/// played next, queued or added to a playlist from its actions: an album's "…" button, or a long press on a song.
///
/// One library in parts: a file per screen under `screens/`, the widgets they share under `widgets/`.
library;

import 'dart:async' show StreamSubscription, Timer, unawaited;
import 'dart:math' as math;

import 'package:flacmn_audio/flacmn_audio.dart' show RecordingStarted, Repeat;
import 'package:flutter/foundation.dart' show LicenseRegistry, defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
// the logo, compiled from its SVG at build time (pubspec's transformer); the compat entry draws it as a picture
// (VectorGraphic's own constructor rasterises it), so it looks the same to the pixel
import 'package:vector_graphics/vector_graphics_compat.dart';

import '../library/connections.dart';
import '../library/gain.dart';
import '../library/labels.dart';
import '../library/library.dart';
import '../library/playlists.dart';
import '../library/rules.dart';
import '../sync/receive.dart';
import '../sync/room.dart';
import '../sync/stream.dart';
import 'collection.dart';
import 'dots.dart';
import 'fill.dart';
import 'icons.dart';
import 'jump_bar.dart';
import 'receiver.dart';
import 'scope_view.dart';
import 'scrubber.dart';
import 'tap.dart';
import 'theme.dart';
import 'watercolor.dart';

part 'screens/album.dart';
part 'screens/albums.dart';
part 'screens/artists.dart';
part 'screens/deck.dart';
part 'screens/devices.dart';
part 'screens/home.dart';
part 'screens/licences.dart';
part 'screens/now_playing.dart';
part 'screens/playlists.dart';
part 'screens/queue.dart';
part 'screens/receive.dart';
part 'screens/room.dart';
part 'screens/search.dart';
part 'screens/settings.dart';
part 'screens/storage.dart';
part 'widgets/album_actions.dart';
part 'widgets/alerts.dart';
part 'widgets/cards.dart';
part 'widgets/cover.dart';
part 'widgets/now_bar.dart';
part 'widgets/page.dart';
part 'widgets/press.dart';
part 'widgets/quality.dart';
part 'widgets/rows.dart';
part 'widgets/settings_group.dart';
part 'widgets/sheets.dart';
part 'widgets/song_row.dart';
part 'widgets/stream_mark.dart';
part 'widgets/swipe.dart';
