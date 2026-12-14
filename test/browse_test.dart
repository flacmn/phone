// Browsing the library: a slider down the side of every card view to scroll through A to Z, a
// swipe anywhere on Albums or Artists to the next view in the row, and a Deck's albums gone while it can't be reached.
import 'dart:convert';
import 'dart:io';

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/app/jump_bar.dart';
import 'package:flacmn/app/screens.dart';
import 'package:flacmn/app/theme.dart';
import 'package:flacmn/library/library.dart';
import 'package:flacmn/sync/receive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory support;

  setUp(() {
    support = Directory.systemTemp.createTempSync('browse');
    addTearDown(() => support.deleteSync(recursive: true));
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(
      const MethodChannel('flacmn_audio'),
      (call) async => call.method == 'folders' ? <String>[] : null,
    );
    for (final ch in ['plugins.flutter.io/path_provider', 'flacmn_audio/computers']) {
      m.setMockMethodCallHandler(
        MethodChannel(ch),
        (call) async => call.method.startsWith('get') ? support.path : null,
      );
    }
  });

  /// 78 albums, three to each letter A to Z, by artists Z to A.
  Collection many() {
    final c = Collection(support: support.path);
    c.library = Library('', [
      for (var i = 0; i < 78; i++)
        Album(
          dir: '/m/$i',
          artist: '${String.fromCharCode(90 - i ~/ 3)} Band',
          year: '${1950 + i}',
          title: '${String.fromCharCode(65 + i ~/ 3)}lbum $i',
          quality: 'lossless',
          fmt: 'FLAC 16/44.1',
          rate: '',
          colour: '#808080',
          size: 1,
          added: i,
          tracks: [Track('/m/$i/1.flac', 'One', 60)],
        ),
    ]);
    return c;
  }

  Future<void> pump(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: theme(), home: home));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(); // the slider, once the list has been measured
  }

  testWidgets('a swipe left or right on Albums goes to the next or previous view; the row follows', (tester) async {
    final c = many();
    await pump(tester, Albums(c: c));
    expect(c.albumsBy, 'title');
    await tester.flingFrom(const Offset(300, 500), const Offset(-200, 0), 1000);
    await tester.pumpAndSettle();
    expect(c.albumsBy, 'artist');
    await tester.flingFrom(const Offset(300, 500), const Offset(-200, 0), 1000);
    await tester.pumpAndSettle();
    expect(c.albumsBy, 'year');
    await tester.flingFrom(const Offset(100, 500), const Offset(200, 0), 1000);
    await tester.pumpAndSettle();
    expect(c.albumsBy, 'artist');
    await tester.flingFrom(const Offset(100, 500), const Offset(200, 0), 1000);
    await tester.pumpAndSettle();
    expect(c.albumsBy, 'title');
    await tester.flingFrom(const Offset(100, 500), const Offset(200, 0), 1000);
    await tester.pumpAndSettle();
    expect(c.albumsBy, 'title', reason: 'the first view: nothing before it');
    // from the left edge it's iOS's swipe back, not the next view
    await tester.dragFrom(const Offset(10, 500), const Offset(250, 0));
    await tester.pumpAndSettle();
    expect(c.albumsBy, 'title');
    // a short nudge isn't a swipe
    await tester.dragFrom(const Offset(300, 500), const Offset(-30, 0));
    await tester.pumpAndSettle();
    expect(c.albumsBy, 'title');
  });

  testWidgets('swiping to a word off the edge of the row brings it in', (tester) async {
    final c = many();
    await pump(tester, Albums(c: c));
    for (var i = 0; i < 5; i++) {
      await tester.flingFrom(const Offset(300, 500), const Offset(-200, 0), 1000);
      await tester.pumpAndSettle();
    }
    expect(c.albumsBy, 'songs');
    final word = tester.getRect(find.text('Songs'));
    expect(word.right, lessThanOrEqualTo(390), reason: 'Songs on the screen');
  });

  testWidgets('a swipe on Artists goes between A–Z and Most albums', (tester) async {
    final c = many();
    await pump(tester, Artists(c: c));
    await tester.flingFrom(const Offset(300, 500), const Offset(-200, 0), 1000);
    await tester.pumpAndSettle();
    expect(c.artistsBy, 'albums');
    await tester.flingFrom(const Offset(100, 500), const Offset(200, 0), 1000);
    await tester.pumpAndSettle();
    expect(c.artistsBy, 'name');
  });

  testWidgets('the slider down the side scrolls through A to Z and says the letter while held', (tester) async {
    final c = many();
    await pump(tester, Albums(c: c));
    final bar = find.byType(JumpBar);
    expect(bar, findsOneWidget);
    final box = tester.getRect(bar);
    expect(find.text('Album 0'), findsOneWidget);
    final g = await tester.startGesture(Offset(box.right - 8, box.top + 12));
    await g.moveBy(const Offset(0, 20));
    await tester.pump();
    expect(find.text('A'), findsOneWidget, reason: 'the letter at the top, by the finger');
    await g.moveTo(Offset(box.right - 8, box.top + box.height / 2));
    await tester.pump();
    expect(
      find.text('M').evaluate().isNotEmpty || find.text('N').evaluate().isNotEmpty,
      isTrue,
      reason: 'half way down: M or N',
    );
    expect(find.textContaining(RegExp('^[MN]lbum')), findsWidgets, reason: 'the list went with it');
    await g.moveTo(Offset(box.right - 8, box.bottom - 2));
    await tester.pump();
    expect(find.text('Z'), findsOneWidget);
    expect(find.text('Zlbum 77'), findsOneWidget, reason: 'the last album is in view');
    await g.up();
    await tester.pump();
    expect(find.text('Z'), findsNothing, reason: 'the letter goes once let go');
  });

  testWidgets('Year says the decade, Artists the letter; a short list has no slider', (tester) async {
    final c = many()..browse(view: 'year');
    await pump(tester, Albums(c: c));
    final box = tester.getRect(find.byType(JumpBar));
    final g = await tester.startGesture(Offset(box.right - 8, box.top + 40));
    await g.moveTo(Offset(box.right - 8, box.bottom - 2));
    await tester.pump();
    expect(find.descendant(of: find.byType(JumpBar), matching: find.text('1950s')), findsWidgets);
    await g.up();

    final few = Collection(support: support.path)
      ..library = Library('', [
        Album(
          dir: '/m/a',
          artist: 'A',
          title: 'A',
          year: '',
          quality: 'lossless',
          fmt: '',
          rate: '',
          colour: '#808080',
          size: 1,
          tracks: [Track('/m/a/1.flac', 'One', 60)],
        ),
      ]);
    await pump(tester, Albums(c: few));
    final held = await tester.startGesture(const Offset(382, 400));
    await held.moveBy(const Offset(0, 100));
    await tester.pump();
    expect(find.text('A'), findsWidgets); // the album's own title; no square with a letter
    expect(find.byWidgetPredicate((w) => w is Container && w.constraints?.minWidth == 64), findsNothing);
    await held.up();
  });

  group('a Deck out of reach', () {
    /// A port nothing answers on.
    Future<int> closedPort() async {
      final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = s.port;
      await s.close();
      return port;
    }

    test('its albums leave the lists, the queue still finds its songs, and they come back once it answers', () async {
      HttpOverrides.global = null; // real sockets
      File(p.join(support.path, 'pairings.json')).writeAsStringSync(jsonEncode({'pi': 'tok'}));
      final c = Collection(support: support.path);
      await c.rescan();
      final deck = Computer(id: 'pi', name: 'Deck', host: '127.0.0.1', port: await closedPort());
      c.streamer!.remember(deck, [
        const OfferedAlbum(
          id: 'a',
          artist: 'A',
          title: 'On the Deck',
          dir: 'A/T',
          files: [OfferedFile('1.flac', 10)],
          tracks: [OfferedTrack('1.flac', 'One', 60)],
        ),
      ], deck: true);
      await c.rescan();
      expect(c.shown.albums.map((a) => a.title), ['On the Deck'], reason: 'not tried yet: shown');
      final song = c.library.albums.single.tracks.single.path;

      var told = 0;
      c.addListener(() => told++);
      await c.receiver.readPlayer(deck);
      await Future<void>.delayed(Duration.zero);
      expect(c.streamer!.isDown('pi'), isTrue);
      expect(c.shown.albums, isEmpty, reason: 'out of reach: gone from Albums, Artists, Home and Search');
      expect(c.shownByListening(), isEmpty);
      expect(told, greaterThan(0), reason: 'the lists were told');
      expect(c.library.albums, hasLength(1), reason: 'still known');
      expect(c.entry(song)?.album.title, 'On the Deck', reason: 'a song of it in the queue still shows');
      expect(identical(c.shown, c.shown), isTrue, reason: 'one copy, not a new one each build');

      c.streamer!.seen(deck); // found on the Wi-Fi again
      await Future<void>.delayed(Duration.zero);
      expect(c.shown.albums.map((a) => a.title), ['On the Deck'], reason: 'back once it may answer');
      c.dispose();
    });
  });
}
