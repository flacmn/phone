// Every screen and state built with an in-memory library, at phone
// sizes from 320 x 568 to a tablet, sideways, and at the largest text sizes, checked for overflow, tap targets and
// labels. With FLACMN_SHOTS=1 in the environment it also saves each screen as a PNG under docs/audit/mobile-ux/
// (`FLACMN_SHOTS=1 flutter test test/screens_layout_test.dart`), drawn in the app's own faces.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/app/icons.dart';
import 'package:flacmn/app/scope_view.dart' show scopeColour;
import 'package:flacmn/app/screens.dart';
import 'package:flacmn/app/theme.dart';
import 'package:flacmn/app/watercolor.dart';
import 'package:flacmn/library/connections.dart';
import 'package:flacmn/library/library.dart';
import 'package:flacmn/sync/receive.dart';
import 'package:flacmn_audio/flacmn_audio.dart' show EngineState;
import 'package:flutter/cupertino.dart' show CupertinoAlertDialog;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final shots = Platform.environment['FLACMN_SHOTS'] == '1';
final out = Platform.environment['FLACMN_SHOTS_DIR'] ?? 'docs/audit/mobile-ux';

/// A collection whose streaming states can be set from the test.
class _Audit extends Collection {
  bool fetching = false;
  @override
  bool get waiting => fetching;
}

/// Albums with a spread of cover colours (dark, mid-tone and light washes), long names, a compilation, and a lossy one.
final _spec = [
  ('Nina Simone', 'Pastel Blues', 'hires', 'FLAC 24/96', '#5C53A2'),
  ('Alice Coltrane', 'Journey in Satchidananda', 'lossless', 'FLAC 16/44.1', '#E67E22'),
  ('Aphex Twin', 'Selected Ambient Works 85–92', 'lossless', 'ALAC 16/44.1', '#2980B9'),
  ('Björk', 'Homogenic', 'lossy', 'AAC 256', '#20A76B'),
  (
    'Godspeed You! Black Emperor',
    'Lift Your Skinny Fists Like Antennas to Heaven',
    'lossless',
    'FLAC 16/44.1',
    '#808080',
  ),
  ('The Beatles', 'Abbey Road', 'hires', 'FLAC 24/192', '#C0392B'),
  ('Various Artists', 'Late Night Tales: Bonobo', 'lossy', 'MP3 320', '#3D7A3D'),
  ('Kraftwerk', 'Trans-Europa Express', 'lossless', 'FLAC 16/44.1', '#E8D44D'),
];

Future<_Audit> _collection(WidgetTester tester, {bool music = true}) async {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('flacmn_audio'),
    (call) async => null,
  );
  final support = Directory.systemTemp.createTempSync('support');
  addTearDown(() => support.deleteSync(recursive: true));
  for (final ch in ['plugins.flutter.io/path_provider', 'flacmn_audio/computers']) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannel(ch),
      (call) async => call.method.startsWith('get') ? support.path : null,
    );
  }
  final c = _Audit();
  if (!music) return c;
  final dir = Directory.systemTemp.createTempSync('audit');
  addTearDown(() => dir.deleteSync(recursive: true));
  final albums = <Album>[];
  for (final (i, (artist, title, q, fmt, colour)) in _spec.indexed) {
    final d = '${dir.path}/$artist/$title';
    Directory(d).createSync(recursive: true);
    await tester.runAsync(() async => File('$d/cover.png').writeAsBytesSync(await _cover(hexColour(colour), i)));
    albums.add(
      Album(
        dir: d,
        artist: artist,
        title: title,
        year: '${1965 + i * 6}',
        quality: q,
        fmt: fmt,
        rate: '',
        colour: colour,
        trace: colour,
        size: 300000000 + i * 41000000,
        added: 100 - i,
        player: i == 1 || i == 6 ? 'flacmn deck on flacmn' : '', // two streamed from flacmn deck
        genres: [if (i.isEven) 'Jazz' else 'Electronic', if (i % 3 == 0) 'Ambient and Experimental Electronic Music'],
        cover: Cover.file('$d/cover.png'),
        tracks: [
          for (var t = 0; t < 7; t++)
            Track(
              '$d/${t + 1}.flac',
              t == 2 ? 'A song with a very long title that goes on (Extended Mix)' : 'Song ${t + 1}',
              180.0 + t * 37,
              artist: artist == 'Various Artists' ? 'Guest ${t + 1}' : '',
            ),
        ],
      ),
    );
  }
  c.library = Library('', albums);
  c.folders = [dir.path, '/storage/emulated/0/Music'];
  await tester.runAsync(() async {
    for (final a in albums) {
      await c.coverBytes(a);
    }
  });
  return c;
}

/// A cover: the album's colour with a few shapes on it, so the renders read like a library.
Future<Uint8List> _cover(Color colour, int seed) async {
  final rec = ui.PictureRecorder(), canvas = Canvas(rec);
  const s = 300.0;
  final hsl = HSLColor.fromColor(colour);
  canvas.drawRect(const Rect.fromLTWH(0, 0, s, s), Paint()..color = hsl.withLightness(0.85).toColor());
  canvas.drawCircle(Offset(80 + seed * 20.0, 140), 90 + seed * 4.0, Paint()..color = colour);
  canvas.drawRect(Rect.fromLTWH(40, 220 - seed * 6.0, 220, 30), Paint()..color = hsl.withLightness(0.2).toColor());
  final img = await rec.endRecording().toImage(300, 300);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

final _root = GlobalKey();

Future<void> _pump(
  WidgetTester tester,
  Collection c,
  Widget home, {
  Size size = const Size(390, 844),
  double text = 1,
  TargetPlatform platform = TargetPlatform.android,
  EdgeInsets insets = const EdgeInsets.only(top: 47, bottom: 34),
}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  tester.view.padding = FakeViewPadding(top: insets.top * 3, bottom: insets.bottom * 3);
  tester.view.viewPadding = FakeViewPadding(top: insets.top * 3, bottom: insets.bottom * 3);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _root,
      child: MaterialApp(
        key: UniqueKey(), // a fresh navigator each time: nothing left open from before
        theme: theme().copyWith(platform: platform),
        debugShowCheckedModeBanner: false,
        home: home,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
          child: child!,
        ),
      ),
    ),
  );
  await _settle(tester);
}

/// Home's mn and the live scopes never settle: pump a while instead.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  if (shots) {
    // covers decode in real time: let them, for the renders
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _shot(WidgetTester tester, String name) async {
  if (!shots) return;
  await tester.runAsync(() async {
    final ro = _root.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await ro.toImage(pixelRatio: 1.5);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    Directory(out).createSync(recursive: true);
    File('$out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

Future<void> _open(WidgetTester tester, Finder f) async {
  await tester.tap(f);
  await _settle(tester);
}

Future<void> _back(WidgetTester tester) async {
  Navigator.of(
    _root.currentContext!.findAncestorStateOfType<NavigatorState>()?.context ??
        tester.element(find.byType(Navigator).first),
  ).maybePop();
  await _settle(tester);
}

void _noOverflow(WidgetTester tester, String where) => expect(tester.takeException(), isNull, reason: where);

/// Runs [body], collecting every layout error it raises (with the widget that caused it) rather than stopping at the
/// first, so one run lists every screen that doesn't fit.
Future<List<String>> _collect(Future<void> Function() body) async {
  final found = <String>[];
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    final s = d.toString();
    final at = RegExp(r'The relevant error-causing widget was:\s+(\S+)\s+(\S+)').firstMatch(s);
    found.add('${d.exceptionAsString().split('\n').first} (${at?[1]} ${at?[2]?.split('/').last})');
  };
  try {
    await body();
  } finally {
    FlutterError.onError = old;
  }
  return found;
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    Future<ByteData> font(String f) async => ByteData.sublistView(File('assets/fonts/$f').readAsBytesSync());
    await (FontLoader('Heros')
          ..addFont(font('texgyreheros-regular.otf'))
          ..addFont(font('texgyreheros-bold.otf')))
        .load();
    await (FontLoader('Plex Mono')..addFont(font('IBMPlexMono-Medium.otf'))).load();
    // Material's icons (the back arrow) for the renders, from the Flutter SDK running the test
    final icons = File(
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
    if (icons.existsSync()) {
      await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())))).load();
    }
  });

  testWidgets('browse: every way Albums lists them and both Artists sorts fit, 320 x 568 and 390 x 844', (
    tester,
  ) async {
    final c = await _collection(tester);
    await c.play([for (final t in c.library.albums[2].tracks) t.path], 1);
    final found = await _collect(() async {
      for (final size in const [Size(320, 568), Size(390, 844)]) {
        for (final text in [1.0, 3.1]) {
          for (final view in Collection.albumViews) {
            c.browse(view: view);
            await _pump(
              tester,
              c,
              Albums(c: c),
              size: size,
              text: text,
            );
            if (text == 1) await _shot(tester, 'b04-albums-$view-${size.width.toInt()}');
          }
          for (final sort in Collection.artistSorts) {
            c.browse(sort: sort);
            await _pump(
              tester,
              c,
              Artists(c: c),
              size: size,
              text: text,
            );
            if (text == 1) await _shot(tester, 'b04-artists-$sort-${size.width.toInt()}');
          }
        }
      }
    });
    expect(found, isEmpty);
    // the switch's words, the chosen one marked for a screen reader
    c.browse(view: 'year');
    await _pump(tester, c, Albums(c: c));
    for (final w in Albums.views.values) {
      expect(find.text(w), findsOneWidget);
    }
    expect(find.text('2000s'), findsOneWidget); // a decade's heading, as a caption
    expect(
      tester.getSemantics(find.ancestor(of: find.text('Year'), matching: find.byType(Semantics)).first),
      matchesSemantics(isButton: true, isSelected: true, hasSelectedState: true, label: 'Year', hasTapAction: true),
    );
    // a genre leads to its albums
    await _open(tester, find.text('Genre'));
    await _open(tester, find.text('Jazz'));
    expect(find.text('Pastel Blues'), findsOneWidget);
    expect(find.text('Homogenic'), findsNothing);
    await _back(tester);
    // every song A to Z; a tap plays on through its album
    await _open(tester, find.text('Songs'));
    expect(find.text('A song with a very long title that goes on (Extended Mix)'), findsWidgets);
    await _open(tester, find.text('Song 1').first);
    expect(c.queue.length, 7);
    expect(c.queue.first, endsWith('/1.flac'));
    // Artists: the most albums first
    c.browse(view: 'title', sort: 'albums');
    await _pump(tester, c, Artists(c: c));
    expect(find.text('Most albums'), findsOneWidget);
  });

  testWidgets('Home has a Devices row between Search and Settings; it opens Paired, Nearby and Enter address', (
    tester,
  ) async {
    final c = await _collection(tester);
    await _pump(tester, c, Home(c: c));
    final y = [
      for (final w in ['Search', 'Devices', 'Settings']) tester.getTopLeft(find.text(w)).dy,
    ];
    expect(y[0] < y[1] && y[1] < y[2], isTrue);
    await _open(tester, find.text('Devices'));
    expect(find.text('Paired'), findsOneWidget);
    expect(find.text('None paired'), findsOneWidget);
    expect(find.text('Nearby'), findsOneWidget);
    expect(find.text('Enter address…'), findsOneWidget);
    _noOverflow(tester, 'devices');
  });

  testWidgets('first launch, no music: the two ways in, on both platforms', (tester) async {
    final c = await _collection(tester, music: false);
    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      await _pump(tester, c, Home(c: c), platform: platform);
      _noOverflow(tester, 'first run');
      expect(find.text('Choose a folder'), findsOneWidget);
      expect(find.text('Connect to computer'), findsOneWidget);
      expect(find.text('Copy from a computer'), findsNothing);
      expect(find.text('Connect a Deck'), findsNothing);
      await _shot(tester, '01-first-run-${platform.name}');
    }
    await _pump(tester, c, Home(c: c), size: const Size(320, 568), text: 2);
    _noOverflow(tester, 'first run, small phone, 2x text');
    await _shot(tester, '01-first-run-320-2x');
  });

  testWidgets('every screen, in the order a listener meets them', (tester) async {
    final c = await _collection(tester);
    c.swipeHint = true;
    await _pump(tester, c, Home(c: c));
    await _shot(tester, '03-home-recently-added');
    await _open(tester, find.text('Albums'));
    await _shot(tester, '04-albums');
    await _open(tester, find.text('Journey in Satchidananda'));
    await _shot(tester, '05-album');
    await tester.drag(find.byType(ListView).last, const Offset(0, -500));
    await _settle(tester);
    await _shot(tester, '05-album-songs');
    await tester.longPress(find.text('Song 2'));
    await _settle(tester);
    await _shot(tester, '06-song-sheet');
    await tester.tap(find.text('Cancel'));
    await _settle(tester);
    await tester.tap(find.text('Song 1'));
    await _settle(tester);
    // the playing bar takes the screen's colour: the album's on its page, off-white elsewhere
    Color barColour() =>
        (tester
                    .widget<DecoratedBox>(
                      find.descendant(of: find.byType(NowBar), matching: find.byType(DecoratedBox)).first,
                    )
                    .decoration
                as BoxDecoration)
            .color!;
    expect(barColour(), isNot(scr), reason: "on an album's page the bar is its wash");
    await _shot(tester, '06b-album-playing-bar');
    c.history = [
      for (final (i, a) in c.library.albums.indexed)
        for (var n = 0; n < 8 - i; n++) (path: a.tracks.first.path, at: DateTime(2026, 11, 1)),
    ];
    await _back(tester);
    await _back(tester);
    await _shot(tester, '07-home-playing');
    expect(barColour(), scr, reason: 'off-white on Home');
    await _open(tester, find.byType(NowBar));
    await _shot(tester, '08-now-playing');
    await tester.tap(find.byKey(const ValueKey('like'))); // the heart (Liked songs)
    await _settle(tester);
    expect(c.isLiked(c.nowPath!), isTrue);
    await _shot(tester, '08-now-playing-liked');
    await _open(tester, find.byTooltip(RegExp('^Queue')));
    await _shot(tester, '09-up-next');
    await _back(tester);
    await _back(tester);
    await _open(tester, find.text('Artists'));
    await _shot(tester, '10-artists');
    await _back(tester);
    await _open(tester, find.text('Playlists'));
    await _shot(tester, '11-playlists');
    await _open(tester, find.text('Liked songs'));
    await _shot(tester, '11-liked-songs');
    await _back(tester);
    c.newPlaylist('Sunday morning');
    c.addToPlaylist(c.playlists.last, [for (final a in c.library.albums.take(3)) a.tracks.first.path]);
    await _settle(tester);
    await _open(tester, find.text('Sunday morning'));
    await _shot(tester, '12-playlist');
    await _back(tester);
    await _open(tester, find.text('Most played'));
    await _shot(tester, '13-most-listened');
    await _back(tester);
    await _back(tester);
    await _open(tester, find.text('Search'));
    await _shot(tester, '14-search');
    await tester.enterText(find.byType(TextField), 'so');
    await _settle(tester);
    await _shot(tester, '15-search-results');
    await _back(tester);
    await _open(tester, find.text('Settings'));
    await _shot(tester, '16-settings');
    await _open(tester, find.textContaining(RegExp(r'^On (My iPhone|this phone)$')));
    await _shot(tester, '17-storage');
    await _back(tester);
    await tester.drag(find.byType(ListView).last, const Offset(0, -600));
    await _settle(tester);
    await _open(tester, find.text('Devices').last); // Settings' one row for them, under its caption
    expect(find.text('Paired'), findsOneWidget);
    expect(find.text('Nearby'), findsOneWidget);
    expect(find.text('Enter address…'), findsOneWidget);
    await _shot(tester, '18-devices');
    await _pump(tester, c, ReceiveScreen(c: c));
    await _shot(tester, '18-receive-looking');
    _noOverflow(tester, 'the walk');
  });

  testWidgets('states: receiving, a player out of reach, fetching, an undo note, an alert', (tester) async {
    final c = await _collection(tester);
    final a = c.library.albums;
    final r = c.receiver
      ..connected = const Computer(id: 'mac', name: 'Studio Mac', host: '192.168.1.20', port: 55324)
      ..albums = [
        for (final x in a.take(4))
          OfferedAlbum(
            id: x.title,
            artist: x.artist,
            title: x.title,
            dir: '${x.artist}/${x.title}',
            files: [OfferedFile('x.flac', x.size)],
          ),
      ]
      ..busy = true;
    r.have[a[0].title] = a[0].size;
    r.have[a[1].title] = a[1].size ~/ 3;
    await _pump(tester, c, ReceiveScreen(c: c));
    await _shot(tester, '19-receive-copying');
    _noOverflow(tester, 'receiving');

    await c.play([for (final t in a[2].tracks) t.path]);
    c.error = "Couldn't reach flacmn deck on flacmn. What was playing stays.";
    await _pump(tester, c, Home(c: c));
    await _shot(tester, '20-home-player-out-of-reach');
    c.dismissError();
    c.fetching = true;
    await _pump(tester, c, NowPlaying(c: c));
    await _shot(tester, '21-now-playing-fetching');
    c.fetching = false;
    await _open(tester, find.byTooltip(RegExp('^Queue')));
    await tester.drag(find.text('Song 4'), const Offset(-300, 0));
    await _settle(tester);
    await _shot(tester, '22-undo-note');
    await _back(tester);

    final pl = c.newPlaylist('Evening');
    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      await _pump(
        tester,
        c,
        PlaylistScreen(c: c, pl: pl),
        platform: platform,
      );
      await _open(tester, find.byTooltip('More for Evening'));
      await _open(tester, find.text('Delete playlist'));
      await _shot(tester, '23-delete-alert-${platform.name}');
      await tester.tap(find.text('Cancel'));
      await _settle(tester);
    }
    _noOverflow(tester, 'states');
  });

  // the sizes a release has to hold up at: the smallest iPhone, a small Android, an iPhone 15, a big Android, a
  // tablet upright and sideways, and a phone sideways
  const sizes = {
    '320x568': Size(320, 568),
    '360x640': Size(360, 640),
    '390x844': Size(390, 844),
    '412x915': Size(412, 915),
    'tablet': Size(820, 1180),
    'sideways': Size(844, 390),
  };
  for (final MapEntry(key: name, value: size) in sizes.entries) {
    for (final text in [1.0, 2.0, 3.1]) {
      // 3.1: iOS's largest accessibility size (AX5)
      testWidgets('every screen fits $name at ${text}x text', (tester) async {
        final c = await _collection(tester);
        await c.play([for (final t in c.library.albums[4].tracks) t.path], 2);
        c.newPlaylist('A playlist with a long name for a small phone');
        final a = c.library.albums[4];
        final screens = <String, Widget Function()>{
          'Home': () => Home(c: c),
          'Albums': () => Albums(c: c),
          'Artists': () => Artists(c: c),
          'Album': () => AlbumScreen(c: c, album: a),
          'Now playing': () => NowPlaying(c: c),
          'Up Next': () => UpNext(c: c),
          'Playlists': () => Playlists(c: c),
          'Playlist': () => PlaylistScreen(c: c, pl: c.playlists.last),
          'Most listened': () => RankedAlbums(c: c),
          'Search': () => Search(c: c),
          'Settings': () => SettingsScreen(c: c),
          'Storage': () => StorageScreen(c: c),
          'Receive': () => ReceiveScreen(c: c),
          'Choose albums': () => ChooseAlbumsScreen(c: c),
        };
        final problems = <String>[];
        for (final MapEntry(key: s, value: build) in screens.entries) {
          final errors = await _collect(
            () => _pump(
              tester,
              c,
              build(),
              size: size,
              text: text,
              insets: size.width > size.height
                  ? const EdgeInsets.only(bottom: 21)
                  : const EdgeInsets.only(top: 47, bottom: 34),
            ),
          );
          problems.addAll([for (final e in errors) '$s at $name, ${text}x: $e']);
          const kept = {'Home', 'Albums', 'Album', 'Now playing', 'Settings'};
          if (kept.contains(s) &&
              (text == 3.1 && name == '390x844' ||
                  text == 2 && name == '320x568' ||
                  text == 1 && (name == 'tablet' || name == 'sideways'))) {
            await _shot(tester, 'size-$name-${text}x-${s.toLowerCase().replaceAll(' ', '-')}');
          }
        }
        // ignore: avoid_print
        if (Platform.environment['FLACMN_AUDIT_VERBOSE'] == '1') print(problems.join('\n'));
        expect(problems, isEmpty);
      });
    }
  }

  testWidgets('tap targets and labels meet Android and iOS guidelines on every screen', (tester) async {
    final c = await _collection(tester);
    await c.play([for (final t in c.library.albums[1].tracks) t.path]);
    final semantics = tester.ensureSemantics();
    final a = c.library.albums[1];
    final screens = <String, Widget Function()>{
      'Home': () => Home(c: c),
      'Albums': () => Albums(c: c),
      'Artists': () => Artists(c: c),
      'Album': () => AlbumScreen(c: c, album: a),
      'Now playing': () => NowPlaying(c: c),
      'Up Next': () => UpNext(c: c),
      'Playlists': () => Playlists(c: c),
      'Search': () => Search(c: c),
      'Settings': () => SettingsScreen(c: c),
      'Receive': () => ReceiveScreen(c: c),
      'Choose albums': () => ChooseAlbumsScreen(c: c),
    };
    final failures = <String>[];
    for (final MapEntry(key: s, value: build) in screens.entries) {
      await _pump(tester, c, build());
      for (final (name, g) in [
        ('Android tap targets (48 dp)', androidTapTargetGuideline),
        ('iOS tap targets (44 pt)', iOSTapTargetGuideline),
        ('labelled tap targets', labeledTapTargetGuideline),
      ]) {
        final e = await g.evaluate(tester);
        if (!e.passed) failures.add('$s, $name: ${e.reason}');
      }
    }
    semantics.dispose();
    if (failures.isNotEmpty) printOnFailure(failures.join('\n'));
    // ignore: avoid_print
    if (Platform.environment['FLACMN_AUDIT_VERBOSE'] == '1') print(failures.join('\n'));
    expect(failures, isEmpty);
  });

  testWidgets("the actions sheet and an alert at a small phone's largest text size", (tester) async {
    final c = await _collection(tester);
    final a = c.library.albums.first;
    final pl = c.newPlaylist('Evening');
    for (final text in [2.0, 3.1]) {
      final errors = await _collect(() async {
        await _pump(
          tester,
          c,
          AlbumScreen(c: c, album: a),
          size: const Size(320, 568),
          text: text,
        );
        await _open(tester, find.byTooltip(RegExp('^More for')));
      });
      await _shot(tester, 'sheet-320x568-${text}x');
      expect(errors, isEmpty, reason: 'the sheet at ${text}x');
      final alert = await _collect(() async {
        await _pump(
          tester,
          c,
          PlaylistScreen(c: c, pl: pl),
          size: const Size(320, 568),
          text: text,
        );
        await _open(tester, find.byTooltip('More for Evening'));
        await tester.ensureVisible(find.text('Delete playlist')); // the actions scroll when they don't fit
        await _open(tester, find.text('Delete playlist'));
      });
      await _shot(tester, 'alert-320x568-${text}x');
      expect(alert, isEmpty, reason: 'the alert at ${text}x');
    }
  });

  testWidgets('a touch just above or below a one-line link still opens it', (tester) async {
    final c = await _collection(tester);
    final a = c.library.albums.firstWhere((a) => a.artist == 'Aphex Twin');
    await _pump(tester, c, AlbumScreen(c: c, album: a));
    final link = tester.getRect(find.text('Aphex Twin'));
    expect(link.height, lessThan(30)); // drawn as one line
    await tester.tapAt(link.bottomCenter + const Offset(0, 8)); // under it, in the space before the details
    await _settle(tester);
    expect(find.byType(ArtistScreen), findsOneWidget);
  });

  test('ink and details on every wash read at AA (4.5:1) or better', () {
    for (var h = 0; h < 360; h += 5) {
      for (final l in [0.1, 0.2, 0.3, 0.4, 0.5]) {
        for (final sat in [0.2, 0.6, 1.0]) {
          final band = HSLColor.fromAHSL(1, h.toDouble(), sat, l).toColor();
          final ink = inkOn(band), detail = Color.alphaBlend(detailOn(band), band);
          final at = 'hue $h, lightness $l, saturation $sat';
          expect(contrastRatio(ink, band), greaterThanOrEqualTo(4.5), reason: at);
          expect(contrastRatio(detail, band), greaterThanOrEqualTo(4.5), reason: at);
        }
      }
    }
  });

  testWidgets('Android says phone, iOS says iPhone', (tester) async {
    final c = await _collection(tester, music: false);
    await _pump(tester, c, Home(c: c), platform: TargetPlatform.android);
    expect(find.textContaining('iPhone'), findsNothing);
    await _pump(tester, c, Home(c: c), platform: TargetPlatform.iOS);
    expect(find.textContaining('Choose a folder in Files'), findsOneWidget);
    final music = await _collection(tester);
    await _pump(tester, music, SettingsScreen(c: music), platform: TargetPlatform.android);
    expect(find.textContaining('iPhone'), findsNothing);
    expect(find.text('On this phone'), findsOneWidget);
  });

  testWidgets('a narrow tile keeps its foot at 12 pt (the quality alone)', (tester) async {
    final c = await _collection(tester);
    for (final size in const [Size(320, 568), Size(375, 667), Size(390, 844)]) {
      // Albums and Home show covers and titles only: an artist's page still has the cards' foot
      final all = ArtistScreen(c: c, name: 'Everyone', albums: c.library.albums);
      for (final (name, screen) in [('Artist', all as Widget)]) {
        final errors = await _collect(() => _pump(tester, c, screen, size: size));
        expect(errors, isEmpty, reason: '$name at $size');
        final feet = find.byKey(const ValueKey('where-quality'));
        expect(feet, findsWidgets, reason: '$name at $size');
        for (final e in feet.evaluate()) {
          // the foot's words are 12 pt with a line height of 1: each box is 12 high unless it was scaled down
          for (final t in find.descendant(of: find.byWidget(e.widget), matching: find.byType(Text)).evaluate()) {
            expect(
              tester.getRect(find.byWidget(t.widget).first).height,
              moreOrLessEquals(12, epsilon: 0.5),
              reason: '$name at $size',
            );
          }
        }
        await _shot(tester, 'foot-${name.toLowerCase()}-${size.width.round()}');
      }
    }
  });

  testWidgets("a swipe's small tag, the stream mark, where an album is, the deck's row", (tester) async {
    final c = await _collection(tester);
    // 6: no format in the list: Downloaded, or flacmn stream (on an artist's cards; Albums is covers and titles only
    //)
    await _pump(tester, c, ArtistScreen(c: c, name: 'Everyone', albums: c.library.albums));
    await _shot(tester, 'fb-06-albums');
    // where an album is shows on its page only: a card has the quality alone
    expect(find.byKey(const ValueKey('where-stream')), findsNothing);
    expect(find.byKey(const ValueKey('where-quality')), findsWidgets);
    // 1: no swipe on an album card: the album's "…", beside Play, brings up Play Next and Add to Queue
    await _pump(tester, c, Albums(c: c));
    expect(find.byTooltip('More for Abbey Road'), findsNothing);
    await _open(tester, find.text('Abbey Road'));
    await _open(tester, find.byTooltip('More for Abbey Road'));
    await _shot(tester, 'fb-01-album-more');
    expect(find.text('Play Next'), findsOneWidget);
    expect(find.text('Add to Queue'), findsOneWidget);
    await tester.tap(find.text('Add to Queue'));
    await _settle(tester);
    await _pump(tester, c, Albums(c: c));
    await _shot(tester, 'fb-01-albums-playing');
    // 3: "flacmn stream" beside Download, the word's foot on the wordmark's, the pair centred on the pill
    await _open(tester, find.text('Journey in Satchidananda'));
    await _shot(tester, 'fb-03-album-streamed');
    final mark = tester.getRect(find.byType(StreamMark).first),
        pill = tester.getRect(
          find
              .ancestor(
                // Download's (Play is outlined too)
                of: find.textContaining('Download'),
                matching: find.byType(OutlinedButton),
              )
              .first,
        );
    expect((mark.center.dy - pill.center.dy).abs(), lessThan(0.6));
    // the artist's albums share the row
    await _pump(tester, c, ArtistScreen(c: c, name: 'Alice Coltrane', albums: [c.library.albums[1]]));
    await _shot(tester, 'fb-06-artist');
    // 8, 9: Settings' own row for flacmn deck, and no "flacmn only reads these" footer
    await _pump(tester, c, SettingsScreen(c: c), platform: TargetPlatform.iOS);
    // no deck paired here: Settings has one Devices row, and nothing else says deck
    expect(find.text('Devices'), findsWidgets);
    expect(find.text('None paired'), findsOneWidget);
    expect(find.text('Add a device'), findsNothing);
    expect(find.textContaining('flacmn deck'), findsNothing);
    expect(find.text('Streaming quality'), findsNothing);
    expect(find.textContaining('flacmn only reads these'), findsNothing);
    await _shot(tester, 'fb-08-settings');
    await tester.drag(find.byType(ListView).last, const Offset(0, -600));
    await _settle(tester);
    await _open(tester, find.text('None paired'));
    expect(find.text('Paired'), findsOneWidget);
    await _shot(tester, 'fb-08-deck');
    _noOverflow(tester, 'feedback');
  });

  testWidgets('rows keep their colour, the charcoal swipe, Now playing, Settings, the deck', (tester) async {
    final c = await _collection(tester);
    Album by(String title) => c.library.albums.firstWhere((x) => x.title.startsWith(title));
    final a = c.library.albums;
    // 1, 2: a song held keeps its album's colour; a swipe's band charcoal both ways, only where the row moved off
    await _pump(tester, c, AlbumScreen(c: c, album: by('Journey')));
    await tester.drag(find.byType(ListView).last, const Offset(0, -420));
    await _settle(tester);
    final hold = await tester.startGesture(tester.getCenter(find.text('Song 2')));
    await tester.pump(const Duration(milliseconds: 300));
    await _shot(tester, 'fb10-01-song-held');
    await hold.cancel();
    await _settle(tester);
    final song = tester.getCenter(find.text('Song 4'));
    for (final (name, dx) in [('right', 90.0), ('right-past', 160.0), ('left', -160.0)]) {
      final g = await tester.startGesture(song);
      for (var i = 0; i < 8; i++) {
        await g.moveBy(Offset(dx / 8, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await _shot(tester, 'fb10-02-song-swipe-$name');
      // nothing white: the band is charcoal and only as wide as the swipe
      final band = find.byWidgetPredicate((w) => w is ColoredBox && w.color == ink);
      expect(band, findsWidgets);
      await g.cancel();
      await _settle(tester);
    }
    // 3: done, the whole song charcoal with the words in paper, for about a second
    await tester.timedDrag(find.text('Song 5'), const Offset(-200, 0), const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 200));
    await _shot(tester, 'fb10-03-song-playing-next');
    expect(find.text('Playing Next'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1200));
    expect(find.text('Playing Next'), findsNothing);
    // 25: an album's "…" and a song's long press bring up the sheet in the album's colour
    await _pump(tester, c, AlbumScreen(c: c, album: by('Homogenic')));
    await _open(tester, find.byTooltip('More for Homogenic'));
    await _shot(tester, 'fb10-25-album-sheet');
    expect(find.text('Send to flacmn deck'), findsNothing); // 10: not on the phone
    await tester.tap(find.text('Cancel'));
    await _settle(tester);
    await _pump(tester, c, AlbumScreen(c: c, album: by('Trans-Europa')));
    await tester.drag(find.byType(ListView).last, const Offset(0, -420));
    await _settle(tester);
    await tester.longPress(find.text('Song 2'));
    await _settle(tester);
    await _shot(tester, 'fb10-25-song-sheet-light');
    await tester.tap(find.text('Cancel'));
    await _settle(tester);

    // 22: Connections on the album's wash
    c.matrix = Matrix.parse(
      gzip.encode(
        utf8.encode(
          jsonEncode({
            'v': 1,
            'roles': ['artist', 'producer', 'musician', 'engineer', 'writer', 'label'],
            'albums': {
              'rg': ['r0', 'r1', 'r2', 'r3'],
              'release': ['', '', '', ''],
              'title': ['Journey in Satchidananda', 'Pastel Blues', 'Ptah, the El Daoud', 'Karma'],
              'artist': ['Alice Coltrane', 'Nina Simone', 'Alice Coltrane', 'Pharoah Sanders'],
              'year': [0, 0, 0, 0],
              'own': [1, 1, 0, 0],
              'pop': [0, 0, 0, 0],
            },
            'people': {
              'mbid': ['p0', 'p1', 'p2'],
              'name': ['Ed Michel', 'Cecil McBee', 'Rashied Ali'],
              'kind': [0, 0, 0],
              'n': [3, 3, 2],
            },
            'credits': {
              'album': [0, 1, 2, 0, 2, 3, 0, 3],
              'person': [0, 0, 0, 1, 1, 1, 2, 2],
              'role': [1, 1, 1, 2, 2, 2, 2, 2],
            },
            'links': {'from': [], 'to': [], 'kind': []},
          }),
        ),
      ),
    );
    await _pump(tester, c, AlbumScreen(c: c, album: by('Journey')));
    await tester.drag(find.byType(ListView).last, const Offset(0, -2000));
    await _settle(tester);
    await _shot(tester, 'fb10-22-connections');
    expect(find.text('Connections'), showConnections ? findsOneWidget : findsNothing); // hidden for now
    expect(find.byWidgetPredicate((w) => w is ColoredBox && w.color == scr), findsNothing); // no paper sheet
    c.matrix = null;

    // 6, 7, 9: Now playing: "Playing at …", AirPlay and the queue beside the skip buttons, the cover lower
    await c.play([for (final t in by('Journey').tracks) t.path]);
    for (final (name, size) in [
      ('390x844', const Size(390, 844)),
      ('320x568', const Size(320, 568)),
      ('sideways', const Size(844, 390)),
    ]) {
      await _pump(
        tester,
        c,
        NowPlaying(c: c),
        size: size,
        insets: size.width > size.height
            ? const EdgeInsets.only(bottom: 21)
            : const EdgeInsets.only(top: 47, bottom: 34),
      );
      await _shot(tester, 'fb10-09-now-playing-$name');
      _noOverflow(tester, 'now playing $name');
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('playing-at'))).data,
        'Playing at FLAC 16\u00A0bit 44.1\u00A0kHz',
      );
      final q = tester.getCenter(find.byTooltip('Queue, 6 after this'));
      expect(q.dy, closeTo(tester.getCenter(find.byTooltip('Next')).dy, 1));
      expect(q.dx, lessThanOrEqualTo(size.width - 16));
    }
    await _pump(tester, c, NowPlaying(c: c), size: const Size(390, 844), text: 2);
    await _shot(tester, 'fb10-09-now-playing-2x');
    _noOverflow(tester, 'now playing 2x');
    // a song from flacmn deck sent smaller says what was sent
    await c.play([for (final t in by('Homogenic').tracks) t.path]);
    await _pump(tester, c, NowPlaying(c: c));
    expect(tester.widget<Text>(find.byKey(const ValueKey('playing-at'))).data, 'Playing at AAC 256\u00A0kbps');
    await _shot(tester, 'fb10-06-now-playing-aac');

    // 17: the song playing in Search's results, in its album's colour with its scope mark
    await c.play([for (final t in by('Pastel').tracks) t.path], 1);
    await _pump(tester, c, Search(c: c));
    await tester.enterText(find.byType(TextField), 'pastel');
    await _settle(tester);
    await _shot(tester, 'fb10-17-search-playing');

    // 23, 24: Albums, the first shelf clear of the back arrow, which has no disc; on paper whatever plays, so the arrow is charcoal
    for (final (name, title) in [('dark', 'Pastel'), ('light', 'Trans-Europa')]) {
      await c.play([by(title).tracks.first.path]);
      await _pump(tester, c, Home(c: c));
      await _open(tester, find.text('Albums'));
      await _shot(tester, 'fb10-23-albums-top-$name');
      final back = tester.getRect(find.byType(BackArrow));
      expect(back.bottom, lessThan(tester.getRect(find.byType(CoverArt).first).top));
      expect(tester.widget<BackArrow>(find.byType(BackArrow)).colour, ink);
    }

    // 11: Most played is paper whatever plays, its playing bar too (album colour only on an album)
    c.history = [for (final x in a.take(3)) (path: x.tracks.first.path, at: DateTime(2026, 11, 1))];
    await c.play([by('Pastel').tracks.first.path]);
    await _pump(tester, c, RankedAlbums(c: c));
    final before = c.washTrace;
    await c.play([by('Abbey').tracks.first.path]);
    await _settle(tester);
    expect(c.washTrace, isNot(before));
    final painted = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((p) => p.painter)
        .whereType<Watercolor>()
        .map((w) => w.colour);
    expect(painted, isEmpty);

    // 14, 15, 16, 12: Settings: Read the library again says what it found; On My iPhone opens; Licences tidy
    await tester.runAsync(c.rescan); // makes the streamer (the folders read as none: put them back)
    c.library = Library('', a);
    c.folders = ['/docs', '/storage/emulated/0/Music'];
    final deck = const Computer(
      id: 'pi',
      name: "Sam's flacmn deck pro",
      host: '192.168.1.30',
      port: 8780,
      kind: 'deck',
    );
    c.streamer!
      ..remember(deck, [], deck: true)
      ..learn('pi', {
        'cert_sha256': '',
        'receive': {'free': 52300000000},
      });
    c.receiver.connected = const Computer(
      id: 'mac',
      name: "flacmn on Sam's MacBook Air",
      host: '192.168.1.20',
      port: 55324,
    );
    final opened = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flacmn_audio'),
      (call) async {
        if (call.method == 'openFolder') opened.add((call.arguments as Map)['path'] as String);
        return call.method == 'openFolder' ? true : null;
      },
    );
    await _pump(tester, c, SettingsScreen(c: c), platform: TargetPlatform.iOS);
    expect(find.text("Sam's flacmn deck pro"), findsWidgets); // 13: just the machine's name
    expect(find.textContaining('flacmn deck on'), findsNothing);
    // On My iPhone opens its page (Storage folded in), and Files from there
    await _open(tester, find.text('On My iPhone'));
    expect(find.text('Storage'), findsNothing);
    await _shot(tester, 'fb10-16-own-folder');
    await tester.tap(find.text('Open in Files'));
    await _settle(tester);
    expect(opened, ['/docs']);
    await _back(tester);
    await _shot(tester, 'fb10-16-settings');
    await _open(tester, find.text("Sam's flacmn deck pro").last);
    expect(find.text('Test away from home'), findsNothing); // 12
    await _back(tester);
    await _pump(
      tester,
      c,
      LicencesScreen(
        c: c,
        licences: Future.value([
          (
            name: 'IBM Plex Mono',
            licence: 'SIL Open Font Licence 1.1',
            notice: 'Copyright © 2017 IBM Corp.',
            texts: [
              'Copyright © 2017 IBM Corp.\n\nThis Font Software is licensed under the SIL Open Font License, Version 1.1.',
            ],
          ),
          (
            name: 'TeX Gyre Heros',
            licence: 'GUST Font Licence',
            notice: 'Copyright 2007–2009 B. Jackowski and J. M. Nowacki',
            texts: ['GUST Font License …'],
          ),
          (
            name: 'crypto',
            licence: 'BSD 3-Clause',
            notice: 'Copyright 2015, the Dart project authors.',
            texts: ['Copyright 2015, the Dart project authors.\n\nRedistribution and use in source and binary forms …'],
          ),
          (
            name: 'flutter',
            licence: 'BSD 3-Clause, MIT, Apache 2.0 and others',
            notice: 'Copyright 2014 The Flutter Authors. All rights reserved.',
            texts: ['…'],
          ),
          (
            name: 'path_provider',
            licence: 'BSD 3-Clause',
            notice: 'Copyright 2013 The Flutter Authors. All rights reserved.',
            texts: ['…'],
          ),
          (
            name: 'vector_graphics',
            licence: 'BSD 3-Clause',
            notice: 'Copyright 2013 The Flutter Authors. All rights reserved.',
            texts: ['…'],
          ),
        ]),
      ),
      platform: TargetPlatform.iOS,
    );
    await _shot(tester, 'fb10-16-licences');
    expect(find.text('Fonts'), findsOneWidget);
    await _open(tester, find.text('IBM Plex Mono'));
    await _shot(tester, 'fb10-16-licence-text');
    await _back(tester);

    // 20: the deck paired, with its room, and no looking for another
    await _pump(tester, c, DeckScreen(c: c), platform: TargetPlatform.iOS);
    await _shot(tester, 'fb10-20-deck-paired');
    expect(find.textContaining('Looking for'), findsNothing);
    expect(find.textContaining('52.3 GB free'), findsOneWidget);
    expect(find.text('Forget'), findsOneWidget);

    // 19: Storage without "the computer stops sending it"
    await _pump(tester, c, StorageScreen(c: c));
    expect(find.textContaining('stops sending'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30)); // the deck screen's look for decks Bonjour misses
    _noOverflow(tester, 'rows and sheets');
  });

  testWidgets('Now playing in two columns sideways, rows and Settings at large text, Play Next tint', (tester) async {
    final c = await _collection(tester);
    await c.play([for (final t in c.library.albums[0].tracks) t.path]);
    // P2: sideways, the cover and every control are on screen without scrolling
    const sideways = Size(844, 390);
    await _pump(
      tester,
      c,
      NowPlaying(c: c),
      size: sideways,
      insets: EdgeInsets.zero,
    );
    for (final f in [find.byTooltip('Next'), find.byTooltip('Previous'), find.byType(CoverArt)]) {
      final r = tester.getRect(f.first);
      expect(r.bottom <= sideways.height && r.top >= 0, isTrue, reason: '$f at $r');
    }
    expect(tester.getRect(find.byType(CoverArt).first).right, lessThan(tester.getRect(find.byTooltip('Next')).left));
    // and drawn whole: the column holding them doesn't scroll (it did by 7 pt, clipping play/pause)
    final column = tester.state<ScrollableState>(
      find.ancestor(of: find.byTooltip('Next'), matching: find.byType(Scrollable)).first,
    );
    expect(column.position.maxScrollExtent, 0);
    // P3: at AX3 and up a card's title takes two lines (the cards again, later)
    await _pump(tester, c, Albums(c: c), text: 2.4);
    // (only the first rows are built at this size, so look at the first)
    expect(tester.widget<Text>(find.text(c.library.albums.first.title).first).maxLines, 2);
    await _pump(tester, c, Albums(c: c));
    expect(tester.widget<Text>(find.text(c.library.albums.first.title).first).maxLines, 1);
    // P4: Settings' Remove goes under the folder's name
    await _pump(tester, c, SettingsScreen(c: c), text: 2.4);
    if (find.text('Remove').evaluate().isNotEmpty) {
      expect(tester.getRect(find.text('Remove').first).left, lessThan(200));
    }
    // P8: Play Next's icon in the album's colour only where it reads at 3:1 on the sheet
    expect(sheetTint(const Color(0xFFE8D44D)), purple);
    expect(sheetTint(const Color(0xFF1F6F78)), const Color(0xFF1F6F78));
    expect(sheetTint(null), purple);
  });

  testWidgets("an album's bar takes the wash once the page scrolls under it", (tester) async {
    final c = await _collection(tester);
    await _pump(tester, c, AlbumScreen(c: c, album: c.library.albums[3]));
    Color? bar() => tester.widget<AppBar>(find.byType(AppBar)).backgroundColor;
    expect(bar(), Colors.transparent);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await _settle(tester);
    expect(bar(), isNot(Colors.transparent));
    await _shot(tester, '05-album-scrolled');
  });

  testWidgets("one flacmn alert on both platforms, neither Material's nor iOS's", (tester) async {
    final c = await _collection(tester);
    final pl = c.newPlaylist('Evening');
    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      await _pump(
        tester,
        c,
        PlaylistScreen(c: c, pl: pl),
        platform: platform,
      );
      await _open(tester, find.byTooltip('More for Evening'));
      await _open(tester, find.text('Delete playlist'));
      expect(find.byType(AlertDialog), findsNothing, reason: platform.name);
      expect(find.byType(CupertinoAlertDialog), findsNothing, reason: platform.name);
      expect(find.byType(Dialog), findsOneWidget, reason: platform.name);
      expect(find.text('Delete Evening?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await _settle(tester);
    }
  });

  testWidgets('a screen reader can queue an album from the list, and the playing bar says Play or Pause', (
    tester,
  ) async {
    final c = await _collection(tester);
    final semantics = tester.ensureSemantics();
    await _pump(tester, c, Albums(c: c));
    final row = tester.getSemantics(find.text('Abbey Road'));
    expect(row.flagsCollection.isButton, isTrue); // a button, not an image
    expect(row.flagsCollection.isImage, isFalse);
    final queue = row
        .getSemanticsData()
        .customSemanticsActionIds!
        .map(CustomSemanticsAction.getAction)
        .firstWhere((a) => a!.label == 'Add to Queue')!;
    tester.binding.renderViews.first.owner!.semanticsOwner!.performAction(
      row.id,
      SemanticsAction.customAction,
      CustomSemanticsAction.getIdentifier(queue),
    );
    await _settle(tester);
    expect(c.queue, [for (final t in c.library.albums.firstWhere((a) => a.title == 'Abbey Road').tracks) t.path]);
    expect(find.bySemanticsLabel(RegExp('^(Play|Pause)\$')), findsOneWidget); // the bar's button
    semantics.dispose();
  });

  testWidgets('the playing bar keeps its height at the largest text size, so lists stay clear of it', (tester) async {
    final c = await _collection(tester);
    await c.play([for (final t in c.library.albums.first.tracks) t.path]);
    await _pump(tester, c, Albums(c: c), text: 3.1);
    final bar = tester.element(find.byType(NowBar));
    expect(tester.getSize(find.byType(NowBar)).height, lessThanOrEqualTo(NowBar.height(bar, c) + 0.5));
  });

  testWidgets("Android's navigation bar is see-through under a wash, never black", (tester) async {
    final c = await _collection(tester);
    await c.play([for (final t in c.library.albums.first.tracks) t.path]);
    for (final screen in [Home(c: c), AlbumScreen(c: c, album: c.library.albums[3]), NowPlaying(c: c)]) {
      await _pump(tester, c, screen);
      expect(SystemChrome.latestStyle?.systemNavigationBarColor, Colors.transparent, reason: '${screen.runtimeType}');
    }
  });

  // The design calls (desktop the reference): paper with nothing queued, an outlined Play,
  // desktop's thin icons; and after trying the build the same day: light only (no dark mode), Home's cover row back,
  // the album page left-aligned
  testWidgets('design: the main screens, a sheet and an alert', (tester) async {
    const n = 'light';
    final c = await _collection(tester);
    Album by(String t) => c.library.albums.firstWhere((a) => a.title.startsWith(t));
    Iterable<Color> washes() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((p) => p.painter)
        .whereType<Watercolor>()
        .map((w) => w.colour);

    // nothing queued: paper, never the most played album's colour
    c.history = [for (final a in c.library.albums.take(3)) (path: a.tracks.first.path, at: DateTime(2026, 11, 1))];
    await _pump(tester, c, Home(c: c), platform: TargetPlatform.iOS);
    expect(c.washTrace, isNull);
    expect(washes(), isEmpty);
    expect(find.text('Most played'), findsOneWidget); // the shelf under the words
    expect(find.byType(CoverArt), findsWidgets);
    await _shot(tester, 'd30-home-$n');
    await _open(tester, find.text('Albums'));
    await _shot(tester, 'd30-albums-$n');
    await _pump(tester, c, SettingsScreen(c: c), platform: TargetPlatform.iOS);
    expect(find.text('Appearance'), findsNothing); // no dark mode on the phone
    await _shot(tester, 'd30-settings-$n');
    await tester.scrollUntilVisible(find.text('Licences'), 200);
    await _settle(tester);
    await _shot(tester, 'd30-settings-end-$n');

    // an album page: Play outlined in the wash's ink, no fill; dark and light washes
    for (final t in ['Pastel', 'Trans-Europa']) {
      await _pump(
        tester,
        c,
        AlbumScreen(c: c, album: by(t)),
        platform: TargetPlatform.iOS,
      );
      final play = tester.widget<OutlinedButton>(
        find.ancestor(of: find.text('Play'), matching: find.byType(OutlinedButton)),
      );
      final on = inkOn(scopeColour(by(t)));
      expect(play.style!.side!.resolve({})!.color, on);
      expect(play.style!.side!.resolve({})!.width, 1.2);
      expect(play.style!.backgroundColor!.resolve({}), Colors.transparent);
      expect(play.style!.foregroundColor!.resolve({}), on);
      await _shot(tester, 'd30-album-${t.toLowerCase()}-$n');
    }
    await _open(tester, find.byTooltip('More for Trans-Europa Express'));
    await _open(tester, find.text('Add to Playlist…'));
    await _shot(tester, 'd30-sheet-add-to-playlist-$n');
    await _open(tester, find.text('New playlist…'));
    await _shot(tester, 'd30-alert-$n');

    // something playing: its album's wash everywhere; Now playing and the queue
    await c.play([for (final t in by('Pastel').tracks) t.path], 1);
    await _pump(tester, c, Home(c: c), platform: TargetPlatform.iOS);
    expect(c.washTrace, by('Pastel').trace);
    await _shot(tester, 'd30-home-playing-$n');
    await _pump(tester, c, NowPlaying(c: c), platform: TargetPlatform.iOS);
    await _shot(tester, 'd30-now-playing-$n');
    // the queue played to its end keeps its last song, so its album stays the wash until it's emptied
    await c.clearUpNext();
    await _pump(tester, c, Home(c: c), platform: TargetPlatform.iOS);
    expect(c.washTrace, by('Pastel').trace);
    c.queue = []; // Now playing emptied
    await _pump(tester, c, Home(c: c), platform: TargetPlatform.iOS);
    expect(c.washTrace, isNull);
    await _pump(tester, c, NowPlaying(c: c), platform: TargetPlatform.iOS);
    await _shot(tester, 'd30-now-playing-empty-$n');
    _noOverflow(tester, 'design calls $n');
  });

  testWidgets("every glyph, desktop's thin outline icons, at the sizes the app draws them", (tester) async {
    const sizes = [14.0, 18.0, 22.0, 28.0, 38.0, 72.0];
    await tester.pumpWidget(
      RepaintBoundary(
        key: _root,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: ColoredBox(
            color: scr,
            child: Wrap(
              children: [
                for (final (bg, fg) in [(scr, ink), (ink, scr)])
                  ColoredBox(
                    color: bg,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final g in Glyph.values)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final s in sizes)
                                  Padding(
                                    padding: const EdgeInsets.all(3),
                                    child: SpcIcon(g, size: s, color: fg),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    tester.view.physicalSize = const Size(1000, 3600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pump();
    // each glyph draws something, at the stroke desktop draws (1.75 of 24), round
    for (final g in Glyph.values) {
      final (f, s) = shapes(g);
      expect(f.getBounds().isEmpty && s.getBounds().isEmpty, isFalse, reason: g.name);
    }
    if (!shots) return;
    await tester.runAsync(() async {
      final ro = _root.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await ro.toImage(pixelRatio: 2);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      Directory(out).createSync(recursive: true);
      File('$out/d30-glyphs.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  });

  // ---- contrast, sizes and Reduce Motion

  /// [a] with no cover and no colour: paper on paper, the case that was invisible.
  Album bare(Album a) => Album(
    dir: '${a.dir} (no cover)',
    artist: a.artist,
    title: a.title,
    year: a.year,
    quality: a.quality,
    fmt: a.fmt,
    rate: a.rate,
    colour: '',
    size: a.size,
    tracks: a.tracks,
    added: a.added,
  );

  testWidgets("the Queue's playing title reads on paper; its mark 3:1 or charcoal", (tester) async {
    final c = await _collection(tester);
    final yellow = c.library.albums.firstWhere((a) => a.title == 'Trans-Europa Express');
    final none = bare(c.library.albums.firstWhere((a) => a.title == 'Homogenic'));
    c.library = Library('', [...c.library.albums.where((a) => a.title != 'Homogenic'), none]);
    for (final a in [yellow, none]) {
      await c.play([for (final t in a.tracks) t.path]);
      await _pump(tester, c, UpNext(c: c), platform: TargetPlatform.iOS);
      final title = tester.widget<Text>(find.text('Song 1').first);
      expect(contrastRatio(title.style!.color!, scr), greaterThanOrEqualTo(4.5), reason: a.title);
      // the paused dot (or the scope) in the album's colour only where it reads at 3:1, else charcoal
      final mark = markOn(scopeColour(a), scr);
      expect(contrastRatio(mark, scr), greaterThanOrEqualTo(3), reason: a.title);
      expect(c.nowAlbum?.title, a.title);
      await _shot(tester, 'a03-queue-${a == none ? 'no-cover' : 'light'}');
      _noOverflow(tester, 'queue ${a.title}');
    }
    for (final (_, _, _, _, hex) in _spec) {
      expect(contrastRatio(markOn(hexColour(hex), scr), scr), greaterThanOrEqualTo(3), reason: hex);
    }
  });

  testWidgets("an album page's back arrow is 3:1 on a light album and one with no cover", (tester) async {
    final c = await _collection(tester);
    final yellow = c.library.albums.firstWhere((a) => a.title == 'Trans-Europa Express');
    final none = bare(c.library.albums.firstWhere((a) => a.title == 'Homogenic'));
    final dark = c.library.albums.firstWhere((a) => a.title == 'Pastel Blues');
    c.library = Library('', [...c.library.albums.where((a) => a.title != 'Homogenic'), none]);
    for (final a in [yellow, none, dark]) {
      await _pump(tester, c, const SizedBox(), platform: TargetPlatform.iOS);
      Navigator.of(tester.element(find.byType(SizedBox).first)).push(
        MaterialPageRoute<void>(
          builder: (_) => AlbumScreen(c: c, album: a),
        ),
      );
      await _settle(tester);
      final arrow = IconTheme.of(tester.element(find.byType(BackGlyph))).color!;
      final wash = scopeColour(a);
      expect(contrastRatio(arrow, wash), greaterThanOrEqualTo(3), reason: a.title);
      if (a == dark) expect(arrow, scr, reason: 'off-white where it reads');
      // a cover-less tile has an edge on paper (P2-9)
      if (a == none) {
        expect(find.byWidgetPredicate((w) => w is ColoredBox && w.color == sunk), findsWidgets);
      }
      await _shot(
        tester,
        'a03-album-${a == none
            ? 'no-cover'
            : a == yellow
            ? 'light'
            : 'dark'}',
      );
    }
  });

  testWidgets('the bar title is whole at 3.1x text, on the smallest phone too', (tester) async {
    final c = await _collection(tester);
    for (final size in [const Size(390, 844), const Size(320, 568)]) {
      await _pump(
        tester,
        c,
        Home(c: c),
        size: size,
        text: 3.1,
        platform: TargetPlatform.iOS,
      );
      for (final page in ['Albums', 'Artists', 'Playlists']) {
        await _open(tester, find.text(page).first);
        final title = find.descendant(of: find.byType(Row), matching: find.text(page)).first;
        final bar = find.ancestor(of: title, matching: find.byType(Row)).first;
        final t = tester.getRect(title), b = tester.getRect(bar);
        expect(t.top, greaterThanOrEqualTo(b.top), reason: '$page ${size.width}');
        expect(t.bottom, lessThanOrEqualTo(b.bottom), reason: '$page ${size.width}');
        expect(t.top, greaterThanOrEqualTo(47 - 0.5), reason: 'under the status bar');
        final p = tester.renderObject<RenderParagraph>(title);
        expect(p.didExceedMaxLines, isFalse, reason: '$page cut at ${size.width}');
        if (page == 'Albums') await _shot(tester, 'a03-albums-3.1x-${size.width.round()}');
        await _back(tester);
      }
      _noOverflow(tester, 'bars at 3.1x');
    }
  });

  testWidgets('long titles whole at 3.1x on the album page and Now playing', (tester) async {
    final c = await _collection(tester);
    final a = c.library.albums.firstWhere((a) => a.title.startsWith('Lift Your'));
    await c.play([for (final t in a.tracks) t.path], 2);
    await _pump(
      tester,
      c,
      AlbumScreen(c: c, album: a),
      text: 3.1,
      platform: TargetPlatform.iOS,
    );
    expect(tester.renderObject<RenderParagraph>(find.text(a.title).first).didExceedMaxLines, isFalse);
    await _shot(tester, 'a03-album-title-3.1x');
    await _pump(tester, c, NowPlaying(c: c), text: 3.1, platform: TargetPlatform.iOS);
    final song = find.text('A song with a very long title that goes on (Extended Mix)');
    expect(tester.renderObject<RenderParagraph>(song).didExceedMaxLines, isFalse);
    await _shot(tester, 'a03-now-playing-3.1x');
    _noOverflow(tester, 'long titles at 3.1x');
  });

  testWidgets('sideways, Home shows its four words, Albums more covers across', (tester) async {
    final c = await _collection(tester);
    await _pump(
      tester,
      c,
      Home(c: c),
      size: const Size(844, 390),
      insets: const EdgeInsets.only(bottom: 21),
      platform: TargetPlatform.iOS,
    );
    for (final w in ['Albums', 'Artists', 'Playlists', 'Search']) {
      final r = tester.getRect(find.text(w));
      expect(r.bottom, lessThanOrEqualTo(390), reason: '$w on screen');
    }
    await _shot(tester, 'a03-home-sideways');
    await _open(tester, find.text('Albums'));
    final covers = find.byType(CoverArt);
    final first = tester.getRect(covers.first);
    expect(first.height, lessThan(390 - 48 - 21), reason: 'a cover shorter than the list');
    expect(tester.getRect(covers.at(2)).top, first.top, reason: 'three or more across');
    await _shot(tester, 'a03-albums-sideways');
    _noOverflow(tester, 'sideways');
  });

  testWidgets("Search's albums are cards on paper, no album-colour band", (tester) async {
    final c = await _collection(tester);
    await _pump(tester, c, Search(c: c), platform: TargetPlatform.iOS);
    await tester.enterText(find.byType(TextField), 'a');
    await _settle(tester);
    final title = tester.widget<Text>(find.text('Abbey Road').first);
    expect(title.style?.color, ink); // the page's ink, not a band's
    await _shot(tester, 'a03-search-albums');
    _noOverflow(tester, 'search');
  });

  testWidgets('with Reduce Motion the playing mark is a still dot', (tester) async {
    final c = await _collection(tester);
    final a = c.library.albums.first;
    await c.play([for (final t in a.tracks) t.path]);
    c.engine = const EngineState(playing: true);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await _pump(tester, c, AlbumScreen(c: c, album: a));
    expect(find.byKey(const ValueKey('scope-still')), findsWidgets);
  });

  testWidgets('a failure is said on the screen it happened on; on Home its row says it', (tester) async {
    final c = await _collection(tester);
    await _pump(tester, c, Home(c: c), platform: TargetPlatform.iOS);
    await _open(tester, find.text('Albums'));
    await _open(tester, find.text('Pastel Blues'));
    c.say('Couldn\'t fetch the song: no connection', failure: true);
    await _settle(tester);
    expect(find.text('Couldn\'t fetch the song: no connection'), findsOneWidget);
    await _shot(tester, 'a03-failure-on-album');
    await _back(tester);
    await _back(tester);
    await tester.pump(const Duration(seconds: 4));
    await _settle(tester);
    c.say('Not here', failure: true);
    await _settle(tester);
    expect(find.text('Not here'), findsNothing, reason: 'Home has its row');
  });

  testWidgets("the sheet's rows are buttons, and Play Next from it says so", (tester) async {
    final c = await _collection(tester);
    final a = c.library.albums.first;
    await c.play([for (final t in a.tracks) t.path]);
    await _pump(
      tester,
      c,
      AlbumScreen(c: c, album: a),
      platform: TargetPlatform.iOS,
    );
    await tester.tap(find.byTooltip('More for ${a.title}'));
    await _settle(tester);
    final h = tester.ensureSemantics();
    expect(tester.getSemantics(find.text('Play Next')), isSemantics(isButton: true, label: 'Play Next'));
    h.dispose();
    await tester.tap(find.text('Play Next'));
    await _settle(tester);
    expect(find.text('Playing Next'), findsOneWidget);
    await _shot(tester, 'a03-play-next-note');
  });

  testWidgets('an album card holds for its sheet, in Albums as on an artist\'s page; no swipe', (tester) async {
    final c = await _collection(tester);
    await _pump(tester, c, Albums(c: c), platform: TargetPlatform.iOS);
    await tester.longPress(find.text('Abbey Road'));
    await _settle(tester);
    expect(find.text('Add to Queue'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await _settle(tester);
    final artist = c.artistOf(c.library.albums.first)!;
    await _pump(
      tester,
      c,
      ArtistScreen(c: c, name: artist.name, albums: artist.albums),
      platform: TargetPlatform.iOS,
    );
    await tester.drag(find.byType(CoverArt).first, const Offset(250, 0));
    await _settle(tester);
    expect(find.byKey(const ValueKey('swipe-done')), findsNothing); // no swipe on cards, here as in Albums
    await tester.longPress(find.byType(CoverArt).first);
    await _settle(tester);
    expect(find.text('Add to Queue'), findsOneWidget);
  });

  testWidgets('no music yet: no Deck on the first screen; Receive still offers it before one is paired', (
    tester,
  ) async {
    final c = await _collection(tester, music: false);
    await _pump(tester, c, Home(c: c), platform: TargetPlatform.iOS);
    expect(find.text('Connect a Deck'), findsNothing); // two ways only
    await _pump(tester, c, ReceiveScreen(c: c), platform: TargetPlatform.iOS);
    expect(find.text('Connect a Deck'), findsOneWidget);
    await _shot(tester, 'a03-receive-deck');
  });
}
