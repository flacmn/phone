// ignore_for_file: avoid_print
// The speed audit's measurements (docs/audit/mobile-speed.md): a synthetic library of 2,000 albums and 25,000 songs,
// timed in the library, in the screens' per-build work, and in a scan from disk. The timings print with
// FLACMN_BENCH=1 (`FLACMN_BENCH=1 flutter test test/speed_test.dart`); without it the same work runs, smaller where
// it touches the disk, and only what the speed fixes promise is checked (lists kept, not worked out again per build).
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flacmn/app/collection.dart';
import 'package:flacmn/app/screens.dart';
import 'package:flacmn/app/theme.dart';
import 'package:flacmn/app/watercolor.dart';
import 'package:flacmn/library/flac.dart';
import 'package:flacmn/library/library.dart';
import 'package:flacmn_audio/flacmn_audio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'library_test.dart' show flacBytes;

final bench = Platform.environment['FLACMN_BENCH'] == '1';

void report(String what, Duration took, [int runs = 1]) {
  if (bench) print('BENCH ${what.padRight(56)} ${(took.inMicroseconds / runs / 1000).toStringAsFixed(3)} ms');
}

/// [f] run [runs] times; the time per run.
T timed<T>(String what, T Function() f, {int runs = 1}) {
  late T out;
  final sw = Stopwatch()..start();
  for (var i = 0; i < runs; i++) {
    out = f();
  }
  report(what, sw.elapsed, runs);
  return out;
}

const _words = [
  'Blue',
  'The',
  'Night',
  'Abbey',
  'Road',
  'Élan',
  'Björk',
  'Sky',
  'Love',
  'Train',
  'Kind',
  'of',
  'River',
  'Song',
  'Hymn',
  'Dream',
  'Café',
  'Moon',
  'Paper',
  '2',
  '10',
  'Live',
  'Suite',
  'No.',
];

/// [albums] albums by [albums] ~/ 8 artists, 12 or 13 songs each, with mixed names, accents and numbers.
List<Album> synthetic(int albums) {
  final r = math.Random(7);
  String name(int n) => [for (var i = 0; i < n; i++) _words[r.nextInt(_words.length)]].join(' ');
  final artists = [for (var i = 0; i < math.max(1, albums ~/ 8); i++) '${r.nextBool() ? 'The ' : ''}${name(2)} $i'];
  return [
    for (var a = 0; a < albums; a++)
      () {
        final artist = artists[r.nextInt(artists.length)], title = '${name(3)} $a', dir = '/m/$artist/$title';
        return Album(
          dir: dir,
          artist: artist,
          title: title,
          year: '${1950 + r.nextInt(70)}',
          quality: 'lossless',
          fmt: 'FLAC 16/44.1',
          rate: '~900 kbps',
          colour: '#5C53A2',
          size: 1,
          added: r.nextInt(1 << 30),
          trace: '#${(r.nextInt(0xFFFFFF)).toRadixString(16).padLeft(6, '0')}',
          tracks: [for (var t = 0; t < 12 + a % 2; t++) Track('$dir/${t + 1} ${name(2)}.flac', name(3), 200)],
        );
      }(),
  ];
}

void main() {
  final albums = synthetic(2000);
  final songs = albums.fold(0, (s, a) => s + a.tracks.length);

  group('library, $songs songs', () {
    test('building, ordering and searching', () {
      final lib = timed('Library(): 2000 albums sorted, indexed', () => Library('', albums));
      timed('Library.combine (paths joined)', () => Library.combine([Library('/root', albums)]));
      final order = timed('titleOrder(), first', lib.titleOrder);
      timed('titleOrder(), again (a rebuild)', lib.titleOrder, runs: 20);
      expect(identical(lib.titleOrder(), lib.titleOrder()), isTrue); // kept: the library doesn't change
      expect(order.length, albums.length);
      timed('recentlyAdded(5), per build', () => lib.recentlyAdded(5), runs: 20);
      timed('artists(), first', lib.artists);
      timed('search("b"), first', () => lib.search('b'));
      timed('search("be"), a keystroke', () => lib.search('be'));
      timed('search("beat abb"), a keystroke', () => lib.search('beat abb'));
      timed('search("beat abb"), again (a rebuild)', () => lib.search('beat abb'), runs: 20);
    });

    test('Most listened, 2000 plays', () {
      final c = Collection()..library = Library('', albums);
      final r = math.Random(3);
      c.history = [
        for (var i = 0; i < 2000; i++)
          (path: (albums[r.nextInt(200)].tracks.first).path, at: DateTime(2026, 11, 1).add(Duration(minutes: i))),
      ];
      final first = timed('albumsByListening(), first', c.albumsByListening);
      timed('albumsByListening(), again (a rebuild)', c.albumsByListening, runs: 20);
      expect(identical(first, c.albumsByListening()), isTrue);
      timed('washTrace (nothing playing: paper)', () => c.washTrace, runs: 20);
      c.history.add((path: albums[1999].tracks.first.path, at: DateTime(2026, 11, 2)));
      expect(c.albumsByListening().any((x) => x.album.dir == albums[1999].dir), isTrue); // a new play counts
    });
  });

  group('screens, 2000 albums', () {
    late Collection c;
    setUp(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flacmn_audio'),
        (call) async => null,
      );
      c = Collection()..library = Library('', albums);
      c.history = [for (var i = 0; i < 2000; i++) (path: albums[i % 300].tracks.first.path, at: DateTime(2026))];
    });

    // an engine report (every 250 ms while playing) rebuilds what listens to the collection
    Future<void> ticks(WidgetTester tester, String what) async {
      await tester.pump();
      final sw = Stopwatch()..start();
      for (var i = 0; i < 20; i++) {
        c.engine = EngineState(index: 0, playing: false, position: i / 4, duration: 200);
        c.notifyListeners();
        await tester.pump();
      }
      report(what, sw.elapsed, 20);
    }

    testWidgets('Albums, Artists, Home and Search on an engine report', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme(),
          home: Albums(c: c),
        ),
      );
      await ticks(tester, 'engine report: Albums open');
      await tester.pumpWidget(
        MaterialApp(
          theme: theme(),
          home: Artists(c: c),
        ),
      );
      await ticks(tester, 'engine report: Artists open');
      await tester.pumpWidget(
        MaterialApp(
          theme: theme(),
          home: Home(c: c),
        ),
      );
      await ticks(tester, 'engine report: Home open');
      await tester.pumpWidget(
        MaterialApp(
          theme: theme(),
          home: Search(c: c),
        ),
      );
      await tester.enterText(find.byType(TextField), 'beat');
      await ticks(tester, 'engine report: Search with results open');
    });

    testWidgets('the small live scope repaints itself, not its row\'s wash', (tester) async {
      final top = c.library.albums[c.library.titleOrder().first]; // the first row in Albums
      c.queue = [top.tracks.first.path];
      c.engine = const EngineState(index: 0, playing: true, duration: 200);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme(),
          home: Albums(c: c),
        ),
      );
      await tester.pump();
      final before = watercolorPaints;
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final per = (watercolorPaints - before) / 30;
      if (bench) print('BENCH ${'washes painted per frame, scope running'.padRight(56)} $per');
      expect(per, lessThan(1)); // the scope's frames don't repaint the washes around it
    });

    testWidgets('Now playing\'s scrubber repaints itself, not the page\'s wash', (tester) async {
      c.queue = [albums[0].tracks.first.path];
      c.engine = const EngineState(index: 0, playing: true, position: 20, duration: 200);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme(),
          home: NowPlaying(c: c),
        ),
      );
      await tester.pump();
      final before = watercolorPaints;
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final per = (watercolorPaints - before) / 30;
      if (bench) print('BENCH ${'washes painted per frame, Now playing'.padRight(56)} $per');
      expect(per, lessThan(1));
    });
  });

  test('other formats are read an album at a time, not a song at a time', () async {
    final dir = Directory.systemTemp.createTempSync('flacmn-speed');
    addTearDown(() => dir.deleteSync(recursive: true));
    for (final a in albums.take(20)) {
      final d = Directory(p.join(dir.path, a.artist, a.title))..createSync(recursive: true);
      for (final t in a.tracks) {
        File(p.join(d.path, '${p.basenameWithoutExtension(t.path)}.m4a')).writeAsBytesSync(const []);
      }
    }
    var inFlight = 0, most = 0;
    Future<AudioMeta?> other(String path) async {
      // the platform's reader: about 5 ms a file
      most = math.max(most, ++inFlight);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      inFlight--;
      return const AudioMeta(info: AudioInfo(sr: 44100, dur: 200, kbps: 256), tags: {'TITLE': 'x'});
    }

    final sw = Stopwatch()..start();
    final lib = await Library.scan(dir.path, other: other);
    report('scan, 20 AAC albums, platform reader 5 ms a file', sw.elapsed);
    expect(lib.albums.length, 20);
    expect(lib.albums.first.fmt, startsWith('AAC'));
    expect(most, greaterThan(1)); // asked together
  });

  test('signatures are what p.relative gives', () {
    final dir = Directory.systemTemp.createTempSync('flacmn-speed');
    addTearDown(() => dir.deleteSync(recursive: true));
    final adir = p.join(dir.path, 'Artist', 'Album');
    for (final f in ['01 One.flac', 'CD2/02 Two.flac', 'cover.jpg', 'back.png']) {
      File(p.join(adir, f))
        ..createSync(recursive: true)
        ..writeAsStringSync(f);
    }
    final files = [p.join(adir, '01 One.flac'), p.join(adir, 'CD2', '02 Two.flac')];
    final images = <String, List<String>>{};
    albumDirs(dir.path, images: images);
    String reference() {
      // the signature as it was worked out before
      final pics = [
        for (final f in ['back.png', 'cover.jpg']) p.join(adir, f),
      ];
      final buf = StringBuffer();
      for (final path in [...files, ...pics]) {
        final st = File(path).statSync();
        buf.write(
          '${p.relative(path, from: adir)}\u0000${st.size}\u0000${st.modified.millisecondsSinceEpoch ~/ 1000}\n',
        );
      }
      return sha1.convert(utf8.encode(buf.toString())).toString();
    }

    expect(signature(files, adir), reference());
    expect(signature(files, adir, images: images[adir]), reference());
  });

  test('covers kept in memory stay within their budget', () async {
    final dir = Directory.systemTemp.createTempSync('flacmn-speed');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File(p.join(dir.path, 'cover.jpg'))..writeAsBytesSync(Uint8List(1 << 20)); // 1 MB
    final c = Collection();
    final many = [
      for (final a in albums.take(200))
        Album(
          dir: a.dir,
          artist: a.artist,
          title: a.title,
          year: a.year,
          quality: a.quality,
          fmt: a.fmt,
          rate: a.rate,
          colour: a.colour,
          size: a.size,
          cover: Cover.file(file.path),
        ),
    ];
    for (final a in many) {
      await c.coverBytes(a);
    }
    var kept = 0;
    for (final a in many) {
      kept += c.coverNow(a)?.length ?? 0;
    }
    if (bench) print('BENCH ${'covers kept after showing 200 x 1 MB'.padRight(56)} ${kept >> 20} MB');
    expect(kept, lessThanOrEqualTo(Collection.coverBudget));
    expect(c.coverNow(many.last), isNotNull); // the newest are kept
  });

  test('scan from disk', () async {
    final n = bench ? 2000 : 100;
    final dir = Directory.systemTemp.createTempSync('flacmn-speed');
    addTearDown(() => dir.deleteSync(recursive: true));
    final root = p.join(dir.path, 'music');
    final header = flacBytes();
    for (final a in albums.take(n)) {
      final d = Directory(p.join(root, a.artist, a.title))..createSync(recursive: true);
      for (final t in a.tracks) {
        File(p.join(d.path, p.basename(t.path))).writeAsBytesSync(header); // a FLAC header: songs that play
      }
    }
    final cache = p.join(dir.path, 'cache.json');
    var sw = Stopwatch()..start();
    final cold = await Library.scan(root, cachePath: cache);
    report('scan, $n albums, nothing cached', sw.elapsed);
    sw = Stopwatch()..start();
    final warm = await Library.scan(root, cachePath: cache);
    report('scan, $n albums, all cached (a launch)', sw.elapsed);
    final written = File(cache).lastModifiedSync();
    sw = Stopwatch()..start();
    await Library.scan(root, cachePath: cache);
    report('scan, $n albums, all cached, again (refresh)', sw.elapsed);
    expect(warm.albums.length, n);
    expect(warm.changed, 0);
    expect([for (final a in warm.albums) a.toJson()].toString(), [for (final a in cold.albums) a.toJson()].toString());
    expect(File(cache).lastModifiedSync(), written); // nothing changed: the cache isn't written again
  }, timeout: const Timeout(Duration(minutes: 5)));
}
