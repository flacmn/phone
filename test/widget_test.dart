import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/app/dots.dart';
import 'package:flacmn/app/icons.dart';
import 'package:flacmn/app/scope_view.dart' show noCoverTrace;
import 'package:flacmn/app/screens.dart';
import 'package:flacmn/app/theme.dart';
import 'package:flacmn/app/watercolor.dart';
import 'package:flacmn/library/labels.dart';
import 'package:flacmn/library/library.dart';
import 'package:flacmn/main.dart' show FlacmnApp;
import 'package:flacmn/sync/receive.dart';
import 'package:flacmn_audio/flacmn_audio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Album album(String artist, String title, String q) => Album(
  dir: '/m/$artist/$title',
  artist: artist,
  title: title,
  year: '1965',
  quality: q,
  fmt: 'FLAC 16/44.1',
  rate: '~900 kbps',
  colour: '#5C53A2',
  size: 1,
  tracks: const [Track('/m/a/1.flac', 'One', 61)],
);

void main() {
  test('a number and its unit never part', () {
    expect(withUnits('FLAC 24/96'), 'FLAC 24\u00A0bit 96\u00A0kHz');
    expect(withUnits('AAC 256'), 'AAC 256\u00A0kbps');
    expect(withUnits(withUnits('FLAC 16/44.1')), withUnits('FLAC 16/44.1')); // once only
  });

  testWidgets("Home: Settings is a word; the mn's dots a window over the Most played covers", (tester) async {
    final c = Collection()..library = Library('', [album('Nina Simone', 'Pastel Blues', 'hires')]);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Home(c: c),
      ),
    );
    expect(
      find.byWidgetPredicate((w) => w is CustomPaint && w.painter.runtimeType.toString() == '_MnWindow'),
      findsOneWidget,
    );
    expect(find.text('Albums'), findsOneWidget); // still read, and found, as the word
    expect(find.byTooltip('Settings'), findsNothing); // no icon: the word
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Music folders'), findsOneWidget);
  });

  testWidgets('home, then Albums A to Z, each saying where it is', (tester) async {
    final c = Collection()
      ..library = Library('', [
        album('Nina Simone', 'Pastel Blues', 'hires'),
        album('The Beatles', 'Abbey Road', 'lossless'),
      ]);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Home(c: c),
      ),
    );
    expect(find.text('Settings'), findsOneWidget); // a word like the others, not an icon
    expect(find.byTooltip('Settings'), findsNothing);
    expect(find.text('2 albums'), findsNothing); // no count under it
    expect(find.text('Now playing'), findsNothing); // the bar at the bottom opens it instead
    // the shelf of covers under the words: nothing played, the newest albums
    expect(find.text('Recently added'), findsOneWidget);
    expect(find.byType(CoverArt), findsNWidgets(2));
    await tester.tap(find.text('Albums'));
    await tester.pumpAndSettle();
    final titles = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList();
    expect(titles.indexOf('Abbey Road'), lessThan(titles.indexOf('Pastel Blues')));
    // the quality on a card, and where an album is only on its page
    expect(find.text('Downloaded'), findsNothing);
    expect(find.text('Hi-res'), findsOneWidget);
    expect(find.text('Lossless'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^Nina Simone')), findsOneWidget); // artist · year
    expect(find.byType(QualityPill), findsNothing);
  });

  testWidgets('make a playlist and add an album to it; no Library stats', (tester) async {
    final c = Collection()..library = Library('', [album('Nina Simone', 'Pastel Blues', 'hires')]);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Home(c: c),
      ),
    );
    expect(find.text('Library stats'), findsNothing);
    await tester.tap(find.text('Playlists'));
    await tester.pumpAndSettle();
    expect(find.text('Liked songs'), findsOneWidget); // always there, first
    await tester.tap(find.text('New playlist'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'Sunday'); // Material's alert on Android, iOS's on iOS
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Add from an album\'s …, or hold a song'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Albums'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pastel Blues'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip(RegExp('^More')).first); // beside Play, under the cover
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(RegExp('^More')).first); // the album's own "…"
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to Playlist…'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(390, 844) * 3; // a phone: the shelf under Recently played
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sunday'));
    await tester.pumpAndSettle();
    expect(find.text('Added to Sunday'), findsOneWidget);
    expect(c.playlists.last.tracks, ['/m/a/1.flac']);
  });

  testWidgets('swipe right on an album to queue it, left to play it next; artists show a cover and their count', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flacmn_audio'),
      (call) async => null,
    );
    Album two(String title, String path) => Album(
      dir: '/m/$title',
      artist: 'Nina Simone',
      title: title,
      year: '',
      quality: 'lossless',
      fmt: 'FLAC 16/44.1',
      rate: '',
      colour: '#5C53A2',
      size: 1,
      tracks: [Track(path, title, 60)],
    );
    final c = Collection()..library = Library('', [for (var i = 0; i < 12; i++) two('Album $i', '/m/$i.flac')]);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Home(c: c),
      ),
    );
    await tester.tap(find.text('Artists'));
    await tester.pumpAndSettle();
    expect(find.text('12 albums'), findsOneWidget); // a card: how many albums under the name
    expect(find.textContaining('Album 0, Album 1'), findsNothing); // not their albums' titles
    expect(find.byType(CoverArt), findsOneWidget);
    Navigator.of(tester.element(find.byType(Artists))).pop(); // as iOS's swipe back does
    await tester.pumpAndSettle();

    await tester.tap(find.text('Albums'));
    await tester.pumpAndSettle();
    // no swipe on an album's cover: the album's "…" plays it next or adds it to the queue
    final w = tester.getSize(find.byType(MaterialApp)).width;
    await tester.timedDrag(find.text('Album 1'), Offset(w * 0.3, 0), const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(c.queue, isEmpty);
    // the album's page: a … beside Play, none on the card
    expect(find.byTooltip('More for Album 1'), findsNothing);
    Future<void> more(String title, String act) async {
      await tester.ensureVisible(find.text(title));
      await tester.pumpAndSettle();
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('More for $title'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More for $title'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(act));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(AlbumScreen))).pop();
      await tester.pumpAndSettle();
    }

    await more('Album 1', 'Add to Queue');
    expect(c.queue, ['/m/1.flac']); // nothing playing: it starts
    c.engine = const EngineState(index: 0);
    await more('Album 2', 'Add to Queue');
    await more('Album 3', 'Play Next');
    expect(c.queue, ['/m/1.flac', '/m/3.flac', '/m/2.flac']); // Play Next went in next
  });

  testWidgets('an open album still plays itself after a rescan moves it in the library', (tester) async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flacmn_audio'),
      (call) async {
        calls.add(call);
        return null;
      },
    );
    Album one(String artist, String title) => Album(
      dir: '/m/$artist/$title',
      artist: artist,
      title: title,
      year: '',
      quality: 'lossless',
      fmt: 'FLAC 16/44.1',
      rate: '',
      colour: '#5C53A2',
      size: 1,
      tracks: [Track('/m/$artist/$title/1.flac', '$title one', 60)],
    );
    final c = Collection()..library = Library('', [one('Nina Simone', 'Pastel Blues')]);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Albums(c: c),
      ),
    );
    await tester.tap(find.text('Pastel Blues'));
    await tester.pumpAndSettle();
    c.library = Library('', [one('Nina Simone', 'Pastel Blues'), one('Aphex Twin', 'Drukqs')]); // a rescan
    c.notifyListeners(); // ignore: invalid_use_of_protected_member
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Play')); // under the larger cover
    await tester.pumpAndSettle();
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(c.queue, ['/m/Nina Simone/Pastel Blues/1.flac']);
    expect(calls.lastWhere((m) => m.method != 'setArtwork').method, 'setQueue'); // the lock screen's cover after
    await tester.tap(find.byType(BackButton)); // off Now playing
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Drukqs'), findsOneWidget); // the list shows the album the rescan found
  });

  testWidgets("an open artist's page follows a rescan: an album received since shows, one gone leaves", (tester) async {
    Album one(String title) => Album(
      dir: '/m/Nina Simone/$title',
      artist: 'Nina Simone',
      title: title,
      year: '',
      quality: 'lossless',
      fmt: 'FLAC 16/44.1',
      rate: '',
      colour: '#5C53A2',
      size: 1,
      tracks: [Track('/m/Nina Simone/$title/1.flac', '$title one', 60)],
    );
    final c = Collection()..library = Library('', [one('Pastel Blues'), one('Wild Is the Wind')]);
    final (:name, :albums) = c.artistOf(c.library.albums.first)!;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: ArtistScreen(c: c, name: name, albums: albums),
      ),
    );
    expect(find.text('Wild Is the Wind'), findsOneWidget);
    c.library = Library('', [one('Pastel Blues'), one('Little Girl Blue')]); // one received, one taken off
    c.notifyListeners(); // ignore: invalid_use_of_protected_member
    await tester.pumpAndSettle();
    expect(find.text('Little Girl Blue'), findsOneWidget);
    expect(find.text('Wild Is the Wind'), findsNothing);
  });

  testWidgets('Search, the last row on Home, opens a page of your most listened albums, then finds', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flacmn_audio'),
      (call) async => null,
    );
    final c = Collection()
      ..library = Library('', [
        Album(
          dir: '/m/Mix',
          artist: 'Various Artists',
          title: 'Mix',
          year: '',
          quality: 'lossless',
          fmt: 'FLAC 16/44.1',
          rate: '',
          colour: '#5C53A2',
          size: 1,
          tracks: const [
            Track('/m/Mix/1.flac', 'Joga', 300, artist: 'Björk'),
            Track('/m/Mix/2.flac', 'Windowlicker', 300, artist: 'Aphex Twin'),
          ],
        ),
        album('Nina Simone', 'Pastel Blues', 'hires'),
      ]);
    c.history = [(path: '/m/Mix/2.flac', at: DateTime(2026, 10, 21))];
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Home(c: c),
      ),
    );
    final rows = [
      for (final r in ['Albums', 'Artists', 'Playlists', 'Search']) tester.getTopLeft(find.text(r)).dy,
    ];
    expect(rows, [...rows]..sort()); // in this order, top to bottom
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    expect(find.text('Most played'), findsOneWidget); // before anything is typed
    expect(find.text('1  Mix'), findsOneWidget);
    expect(find.text('1 play'), findsOneWidget);
    expect(find.textContaining('Pastel Blues'), findsNothing); // not played: not ranked
    await tester.enterText(find.byType(TextField), 'bjo');
    await tester.pump();
    expect(find.text('Most played'), findsNothing);
    expect(find.text('Songs'), findsOneWidget);
    expect(find.text('Joga'), findsOneWidget);
    expect(find.text('Windowlicker'), findsNothing);
    expect(find.text('Björk · Mix'), findsOneWidget); // the song's own artist, not Various Artists
    await tester.tap(find.text('Joga'));
    await tester.pump();
    expect(c.queue, ['/m/Mix/1.flac', '/m/Mix/2.flac']); // plays on through its album
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump();
    expect(find.text('1  Mix'), findsOneWidget); // the cards again

    await tester.tap(find.text('Joga').last); // the playing bar opens Now playing
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.shuffle), findsNothing); // no shuffle, hearts or repeat
    expect(find.byIcon(Icons.favorite_border), findsNothing);
    expect(find.byIcon(Icons.repeat), findsNothing);
  });

  testWidgets('Most listened shows the albums played, the most first, two to a row', (tester) async {
    Album one(String title) => Album(
      dir: '/m/$title',
      artist: 'A',
      title: title,
      year: '',
      quality: 'lossless',
      fmt: 'FLAC 16/44.1',
      rate: '',
      colour: '#5C53A2',
      size: 1,
      tracks: [Track('/m/$title/1.flac', title, 60)],
    );
    final c = Collection()..library = Library('', [one('Rare'), one('Often'), one('Never'), one('Some')]);
    final t = DateTime(2026, 10, 21);
    c.history = [
      for (final (title, n) in [('Often', 3), ('Rare', 1), ('Some', 2)])
        for (var i = 0; i < n; i++) (path: '/m/$title/1.flac', at: t),
    ];
    tester.view.physicalSize = const Size(390, 844) * 3; // a phone held upright: two to a row (more when wider)
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Playlists(c: c),
      ),
    );
    expect(find.text('Recently played'), findsOneWidget);
    expect(find.text('Favorites'), findsNothing);
    expect(
      tester.getTopLeft(find.text('Most played')).dy,
      greaterThan(tester.getTopLeft(find.text('New playlist')).dy),
    ); // under New playlist
    await tester.tap(find.text('Most played'));
    await tester.pumpAndSettle();
    expect(find.text('1  Often'), findsOneWidget);
    expect(find.text('3 plays'), findsOneWidget);
    expect(find.text('3  Rare'), findsOneWidget);
    expect(find.textContaining('Never'), findsNothing); // not played: not ranked
    final first = tester.getTopLeft(find.text('1  Often')), second = tester.getTopLeft(find.text('2  Some'));
    expect((second.dy, second.dx > first.dx), (first.dy, true)); // side by side
    expect(tester.getTopLeft(find.text('3  Rare')).dy, greaterThan(first.dy));
    await tester.tap(find.text('2  Some'));
    await tester.pumpAndSettle();
    expect(find.text('Play'), findsOneWidget); // the album opened
    for (final label in ['Songs', 'Length', 'Format']) {
      expect(find.text(label), findsOneWidget); // the facts, each labelled
    }
  });

  for (final size in const [Size(320, 568), Size(375, 667), Size(390, 844)]) {
    testWidgets('Home, Search, an album and Now playing fit a ${size.width.toInt()} x ${size.height.toInt()} phone', (
      tester,
    ) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flacmn_audio'),
        (call) async => null,
      );
      tester.view.physicalSize = size * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final c = Collection()..library = Library('', [album('Nina Simone', 'Pastel Blues', 'hires')]);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme(),
          home: Home(c: c),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Recently added'), findsOneWidget); // room for the shelf under the words
      c.history = [(path: '/m/a/1.flac', at: DateTime(2026, 10, 21))];
      await tester.tap(find.text('Search'));
      await tester.pumpAndSettle();
      expect(find.text('1  Pastel Blues'), findsOneWidget); // the cards fit too
      await tester.pageBack();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Albums'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pastel Blues'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Play'));
      await tester.pumpAndSettle();
      expect(byGlyph(Glyph.upNext), findsOneWidget);
      expect(tester.takeException(), isNull); // nothing overflowed
    });
  }

  testWidgets("Home's rows are plain: no colour when one is opened", (tester) async {
    final c = Collection()..library = Library('', [album('Nina Simone', 'Pastel Blues', 'hires')]);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Home(c: c),
      ),
    );
    for (final row in ['Albums', 'Artists', 'Playlists', 'Search']) {
      final tile = tester.widget<InkWell>(find.ancestor(of: find.text(row), matching: find.byType(InkWell)).first);
      expect(tile.highlightColor, isNull, reason: row); // the usual grey press (the theme's)
      expect(tile.splashColor, isNull, reason: row);
    }
  });

  testWidgets('with no music, Home shows the two ways to add some', (tester) async {
    final c = Collection();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Home(c: c),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    for (final way in ['Choose a folder', 'Connect to computer']) {
      expect(find.text(way), findsOneWidget);
    }
    expect(find.text('Copy from a computer'), findsNothing);
    await tester.tap(find.text('Connect to computer'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Connect to computer'), findsWidgets); // the screen opened
  });

  testWidgets('a long list has no A to Z index, and no bar: its colours run to the top', (tester) async {
    Album one(String title) => Album(
      dir: '/m/$title',
      artist: 'A',
      title: title,
      year: '',
      quality: 'lossless',
      fmt: 'FLAC 16/44.1',
      rate: '',
      colour: '#5C53A2',
      size: 1,
      tracks: [Track('/m/$title/1.flac', title, 60)],
    );
    final c = Collection()
      ..library = Library('', [
        for (final l in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split('')) ...[one('$l one'), one('$l two')],
      ]);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Albums(c: c),
      ),
    );
    expect(find.bySemanticsLabel(RegExp('^A to Z index')), findsNothing);
    semantics.dispose();
    expect(find.byType(AppBar), findsNothing); // no bar, no title
    expect(find.byType(BackArrow), findsNothing); // nothing to go back to
  });

  testWidgets('Albums has a back arrow at the top left, the first shelf below it', (tester) async {
    final c = Collection()..library = Library('', [album('Nina Simone', 'Pastel Blues', 'hires')]);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Home(c: c),
      ),
    );
    await tester.tap(find.text('Albums'));
    await tester.pumpAndSettle();
    final back = find.byType(BackArrow);
    expect(back, findsOneWidget);
    // no disc, a thicker arrow, the same on every page
    expect(find.descendant(of: back, matching: find.byType(BackGlyph)), findsOneWidget);
    // the first shelf (its cover, not just its title) starts below the arrow
    expect(tester.getBottomLeft(back).dy, lessThan(tester.getTopLeft(find.byType(CoverArt).first).dy));
    expect(find.text('Albums'), findsOneWidget); // the title beside it, Search at the right
    expect(find.byTooltip('Search'), findsOneWidget);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.byType(Albums), findsNothing);
  });

  testWidgets('the swipe hint shows until closed; a swipe from the screen edge is left to going back', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flacmn_audio'),
      (call) async => null,
    );
    final c = Collection()
      ..library = Library('', [album('Nina Simone', 'Pastel Blues', 'hires')])
      ..swipeHint = true;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Albums(c: c),
      ),
    );
    expect(find.textContaining('Swipe right to add'), findsNothing); // albums don't swipe
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: AlbumScreen(c: c, album: c.library.albums.first),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Swipe right to add'), findsOneWidget);
    final w = tester.getSize(find.byType(MaterialApp)).width;
    final row = tester.getCenter(find.text('Pastel Blues')); // a swipe from the edge, over the page
    await tester.timedDragFrom(Offset(4, row.dy), Offset(w * 0.45, 0), const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(c.queue, isEmpty); // from the edge: not a queue swipe
    await tester.tap(find.byTooltip('Got it'));
    await tester.pump();
    expect(find.textContaining('Swipe right to add'), findsNothing);
    expect(c.swipeHint, isFalse);
  });

  testWidgets("a playlist's page says so when a computer's sync deletes it; its name dialog closes cleanly", (
    tester,
  ) async {
    final c = Collection()..library = Library('', [album('Nina Simone', 'Pastel Blues', 'hires')]);
    final pl = c.newPlaylist('Sunday');
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Playlists(c: c),
      ),
    );
    tester.view.physicalSize = const Size(390, 844) * 3; // a phone: the shelf under Recently played
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.drag(
      find.text('Most played'),
      const Offset(0, -200),
    ); // under New playlist, Import playlist, Most played
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sunday'));
    await tester.pumpAndSettle();
    await tester.tap(byGlyph(Glyph.more).first); // Rename, then Cancel and Save: the dialog's
    await tester.pumpAndSettle(); // text is let go once it has closed
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(byGlyph(Glyph.more).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'Monday');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(pl.name, 'Monday');
    c.deletePlaylist(pl); // as a sync from the computer does
    await tester.pumpAndSettle();
    expect(find.text('Deleted on the computer'), findsOneWidget);
    expect(byGlyph(Glyph.more), findsNothing); // nothing left to edit
  });

  testWidgets('deleting a playlist asks first and can be undone', (tester) async {
    final c = Collection()..library = Library('', [album('Nina Simone', 'Pastel Blues', 'hires')]);
    c.newPlaylist('Sunday');
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Playlists(c: c),
      ),
    );
    tester.view.physicalSize = const Size(390, 844) * 3; // a phone: the shelf under Recently played
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.drag(
      find.text('Most played'),
      const Offset(0, -200),
    ); // under New playlist, Import playlist, Most played
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sunday'));
    await tester.pumpAndSettle();
    await tester.tap(byGlyph(Glyph.more).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete playlist'));
    await tester.pumpAndSettle();
    expect(find.text('Delete Sunday?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(c.playlists.length, 2);
    await tester.tap(byGlyph(Glyph.more).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete playlist'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(c.playlists.map((pl) => pl.name), ['Liked songs']);
    expect(find.text('Deleted Sunday'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(c.playlists.map((pl) => pl.name), ['Liked songs', 'Sunday']);
  });

  testWidgets('Undo goes by itself after a few seconds; with VoiceOver on it stays until used', (tester) async {
    tester.view.physicalSize = const Size(390, 844) * 3; // a phone: the shelf under Recently played
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    for (final voiceOver in [false, true]) {
      final c = Collection()..library = Library('', [album('Nina Simone', 'Pastel Blues', 'hires')]);
      c.newPlaylist('Sunday');
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          theme: theme(),
          home: Playlists(c: c),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(accessibleNavigation: voiceOver),
            child: child!,
          ),
        ),
      );
      await tester.drag(
        find.text('Most played'),
        const Offset(0, -200),
      ); // under New playlist, Import playlist, Most played
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sunday'));
      await tester.pumpAndSettle();
      await tester.tap(byGlyph(Glyph.more).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete playlist'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Undo'), findsOneWidget, reason: 'VoiceOver $voiceOver');
      await tester.pump(noteTime + const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      if (voiceOver) {
        // WCAG 2.2.1: up longer only while VoiceOver is on
        expect(find.text('Undo'), findsOneWidget, reason: 'stays up for VoiceOver');
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(c.playlists.any((pl) => pl.name == 'Sunday'), isTrue);
      } else {
        expect(find.text('Undo'), findsNothing, reason: 'gone by itself');
      }
    }
  });

  test('the machines are shown by their own names, and a deck is told by its TXT record', () {
    expect(shownName("flacmn on Sam's MacBook Air"), "Sam's MacBook Air");
    expect(shownName('flacmn deck on flacmn'), 'flacmn');
    expect(shownName("Sam's flacmn deck pro"), "Sam's flacmn deck pro");
    expect(shownName('Albums sent from Studio Mac'), 'Studio Mac');
    expect(
      isDeck(const Computer(id: 'pi', name: "Sam's flacmn deck pro", host: 'h', port: 8780, kind: 'deck')),
      isTrue,
    );
    expect(isDeck(const Computer(id: 'pi', name: 'Living room', host: 'h', port: 8780, kind: 'deck')), isTrue);
    expect(isDeck(const Computer(id: 'pi', name: 'flacmn deck on flacmn', host: 'h', port: 8780)), isTrue); // older
    expect(isDeck(const Computer(id: 'm', name: "flacmn on Sam's MacBook Air", host: 'h', port: 1)), isFalse);
    expect(Computer.fromMap({'id': 'pi', 'name': 'x', 'host': 'h', 'port': 1, 'kind': 'deck'}).kind, 'deck');
    expect(foundWords(0), 'No new albums found');
    expect(foundWords(1), '1 new album found');
    expect(foundWords(3), '3 new albums found');
  });

  testWidgets('Now playing has no scope page, links to the album and artist, and greys Next on the last song', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flacmn_audio'),
      (call) async => null,
    );
    final c = Collection()..library = Library('', [album('Nina Simone', 'Pastel Blues', 'lossy')]);
    await c.play(['/m/a/1.flac']);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: NowPlaying(c: c),
      ),
    );
    await tester.pump();
    expect(find.byType(PageView), findsNothing); // the cover alone; the live scope is the scrubber
    expect(find.text('Scope'), findsNothing);
    expect(
      tester.widget<IconButton>(find.ancestor(of: byGlyph(Glyph.next), matching: find.byType(IconButton))).onPressed,
      isNull,
    );
    // what it's playing at, with no Lossy or Lossless word, its dot grey for lossy, not red
    final at = tester.widget<Text>(find.byKey(const ValueKey('playing-at'))).data!;
    expect(at, startsWith('Playing at '));
    expect(at, isNot(contains('Lossy')));
    expect(find.byType(QualityPill), findsNothing);
    final dot = tester.widget<Container>(
      find.descendant(
        of: find.ancestor(of: find.byKey(const ValueKey('playing-at')), matching: find.byType(Row)).first,
        matching: find.byType(Container),
      ),
    );
    expect((dot.decoration! as BoxDecoration).color, const Color(0xFFA3A1A8));
    // the controls: the output picker's place, previous, play, next, then the queue, in one row
    final y = tester.getCenter(byGlyph(Glyph.next)).dy;
    expect(tester.getCenter(find.byTooltip('Queue')).dy, closeTo(y, 1));
    expect(tester.getCenter(find.byTooltip('Queue')).dx, greaterThan(tester.getCenter(byGlyph(Glyph.next)).dx));
    await tester.tap(find.text('Nina Simone'));
    await tester.pumpAndSettle();
    expect(find.text('Pastel Blues'), findsWidgets); // the artist's albums
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pastel Blues'));
    await tester.pumpAndSettle();
    expect(find.text('Play'), findsOneWidget); // the album
  });

  testWidgets('an album received smaller says so', (tester) async {
    expect(sentSmaller('/d/From flacmn/Nina Simone/Pastel Blues (AAC 256)'), isTrue);
    expect(sentSmaller('/d/From flacmn/Nina Simone/Pastel Blues'), isFalse);
    expect(sentSmaller('/m/Nina Simone/Live (MP3 320)'), isFalse); // not one flacmn sent
  });

  testWidgets('an album on flacmn deck says so on its page, with Download', (tester) async {
    final on = album('Nina Simone', 'Pastel Blues', 'lossless');
    final streamed = Album(
      dir: on.dir,
      artist: on.artist,
      title: on.title,
      year: on.year,
      quality: on.quality,
      fmt: on.fmt,
      rate: '',
      colour: on.colour,
      size: 30000000,
      tracks: on.tracks,
      player: 'flacmn deck on flacmn',
    );
    final c = Collection()..library = Library('', [streamed]);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: AlbumScreen(c: c, album: streamed),
      ),
    );
    expect(find.text('stream'), findsOneWidget); // "flacmn stream" beside Download
    expect(find.text('Download · 30 MB'), findsOneWidget);
  });

  testWidgets(
    "an album page's back arrow is off-white, darkened to 3:1 on a light wash, its \u2026 in the wash's ink",
    (tester) async {
      final on = album('Nina Simone', 'Pastel Blues', 'lossless');
      final light = Album(
        dir: on.dir,
        artist: on.artist,
        title: on.title,
        year: on.year,
        quality: on.quality,
        fmt: on.fmt,
        rate: on.rate,
        colour: on.colour,
        size: on.size,
        tracks: on.tracks,
        trace: '#f0e68c',
      );
      final c = Collection()..library = Library('', [light]);
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(theme: theme(), navigatorKey: nav, home: const SizedBox()));
      nav.currentState!.push(
        MaterialPageRoute(
          builder: (_) => AlbumScreen(c: c, album: light),
        ),
      );
      await tester.pumpAndSettle();
      final arrowColour = IconTheme.of(
        tester.element(find.descendant(of: find.byType(BackButton), matching: find.byType(BackGlyph))),
      ).color!;
      // off-white where it reads; on this light wash the nearest shade of it that
      // reaches 3:1
      expect(arrowColour, backOn(hexColour('#f0e68c')));
      expect(arrowColour, isNot(scr));
      expect(contrastRatio(arrowColour, hexColour('#f0e68c')), greaterThanOrEqualTo(3));
      final more = tester.widget<SpcIcon>(
        find.descendant(of: find.byTooltip('More for Pastel Blues'), matching: find.byType(SpcIcon)),
      );
      expect(more.color, isNot(scr)); // the wash is light, so its ink (the "…") is dark
    },
  );

  testWidgets('the version shown is the one in pubspec.yaml', (tester) async {
    final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    expect(line.split(':').last.trim(), appVersion);
  });

  testWidgets('Home, Albums, an album and Now playing hold up at the largest text size', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flacmn_audio'),
      (call) async => null,
    );
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final c = Collection()..library = Library('', [album('Nina Simone', 'Pastel Blues', 'hires')]);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Home(c: c),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull, reason: 'Home');
    await tester.tap(find.text('Albums'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'Albums');
    await tester.tap(find.text('Pastel Blues'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'the album');
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'Now playing');
  });

  testWidgets("an artist shows the photo in their folder, else their most listened album's cover", (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flacmn_audio'),
      (call) async => null,
    );
    final dir = Directory.systemTemp.createTempSync('artist');
    addTearDown(() => dir.deleteSync(recursive: true));
    Album one(String artist, String title) => Album(
      dir: '${dir.path}/$artist/$title',
      artist: artist,
      title: title,
      year: '',
      quality: 'lossless',
      fmt: 'FLAC 16/44.1',
      rate: '',
      colour: '#5C53A2',
      size: 1,
      tracks: [Track('${dir.path}/$artist/$title/1.flac', title, 60)],
    );
    final c = Collection()..library = Library('', [one('Nina', 'A'), one('Nina', 'B'), one('Rae', 'C')]);
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    );
    await tester.runAsync(() async {
      Directory('${dir.path}/Rae').createSync(recursive: true);
      File('${dir.path}/Rae/artist.png').writeAsBytesSync(png);
      expect(await c.artistImage('Rae', [c.library.albums[2]]), png);
      expect(await c.artistImage('Nina', c.library.albums.sublist(0, 2)), isNull);
    });
    c.history.add((path: '${dir.path}/Nina/B/1.flac', at: DateTime(2026)));
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Artists(c: c),
      ),
    );
    await tester.pump();
    await tester.pump(); // the photo's future, already read
    expect(find.text('2 albums'), findsOneWidget); // Nina's albums, under her name
    expect(find.text('A, B'), findsNothing); // no albums' titles
    expect(find.text('1 album'), findsOneWidget);
    expect(find.text('1'), findsNothing); // no rank numbers
    expect(tester.widget<CoverArt>(find.byType(CoverArt)).album.title, 'B'); // Nina: her most listened album
    expect(find.byType(Image), findsOneWidget); // Rae: the photo
  });

  testWidgets("a song that can't play shows as a row on Home with Skip", (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flacmn_audio'),
      (call) async => null,
    );
    final a = Album(
      dir: '/m/a',
      artist: 'Nina',
      title: 'Blue',
      year: '',
      quality: 'lossless',
      fmt: 'FLAC 16/44.1',
      rate: '',
      colour: '#5C53A2',
      size: 1,
      tracks: [Track('/m/a/1.flac', 'One', 60), Track('/m/a/2.flac', 'Two', 60)],
    );
    final c = Collection()..library = Library('', [a]);
    await c.play(['/m/a/1.flac', '/m/a/2.flac']);
    c.error = "Couldn't play One";
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Home(c: c),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text("Couldn't play One"), findsOneWidget);
    await tester.tap(find.text('Skip'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text("Couldn't play One"), findsNothing);
  });

  testWidgets('let go, the dots fill once all the way across even when the reading was quicker', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Scaffold(
          body: PullToRefresh(
            onRefresh: () async => calls++, // done at once
            child: ListView(children: [for (var i = 0; i < 5; i++) SizedBox(height: 60, child: Text('row $i'))]),
          ),
        ),
      ),
    );
    final g = await tester.startGesture(tester.getCenter(find.text('row 0')));
    for (var i = 0; i < 10; i++) {
      await g.moveBy(const Offset(0, 30));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(calls, 1);
    await tester.pump(mnFillTime - const Duration(milliseconds: 400));
    expect(find.byType(MnDots), findsOneWidget); // still filling
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.byType(MnDots), findsNothing); // one cycle, then it closes
  });

  testWidgets("pulling a list down reads again, with the mn's dots in place of a spinner", (tester) async {
    final done = Completer<void>();
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Scaffold(
          body: PullToRefresh(
            onRefresh: () {
              calls++;
              return done.future;
            },
            child: ListView(children: [for (var i = 0; i < 5; i++) SizedBox(height: 60, child: Text('row $i'))]),
          ),
        ),
      ),
    );
    final g = await tester.startGesture(tester.getCenter(find.text('row 0')));
    for (var i = 0; i < 10; i++) {
      await g.moveBy(const Offset(0, 30));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.byType(MnDots), findsOneWidget); // filling in as it's pulled
    await g.up();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(calls, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(MnDots), findsOneWidget); // running while it reads
    done.complete();
    await tester.pumpAndSettle();
    expect(find.byType(MnDots), findsNothing);
    expect(calls, 1);
  });

  testWidgets("a playlist's … opens flacmn's sheet, and Delete asks first", (tester) async {
    final c = Collection()..library = Library('', [album('Nina Simone', 'Pastel Blues', 'hires')]);
    final pl = c.newPlaylist('Evening');
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: PlaylistScreen(c: c, pl: pl),
      ),
    );
    await tester.tap(find.byTooltip('More for Evening'));
    await tester.pumpAndSettle();
    expect(find.text('Add to Queue'), findsOneWidget);
    expect(find.text('Rename'), findsOneWidget);
    await tester.tap(find.text('Delete playlist'));
    await tester.pumpAndSettle();
    expect(find.text('Delete Evening?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(c.playlists, contains(pl));
  });

  testWidgets('the playing bar opens Now playing, and its back arrow goes back', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flacmn_audio'),
      (call) async => null,
    );
    final c = Collection()..library = Library('', [album('Nina Simone', 'Pastel Blues', 'hires')]);
    await c.play(['/m/a/1.flac']);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Albums(c: c),
      ),
    );
    await tester.pump();
    await tester.tap(find.byType(NowBar));
    await tester.pumpAndSettle();
    expect(find.byType(NowPlaying), findsOneWidget);
    expect(find.byType(Hero), findsNothing); // no covers moving
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(NowPlaying), findsNothing);
  });

  testWidgets('swiping the playing bar skips: left to the next song, right back', (tester) async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flacmn_audio'),
      (call) async {
        calls.add(call);
        return null;
      },
    );
    final a = Album(
      dir: '/m/a',
      artist: 'Nina',
      title: 'Blue',
      year: '',
      quality: 'lossless',
      fmt: 'FLAC 16/44.1',
      rate: '',
      colour: '#5C53A2',
      size: 1,
      tracks: [Track('/m/a/1.flac', 'One', 60), Track('/m/a/2.flac', 'Two', 60)],
    );
    final c = Collection()..library = Library('', [a]);
    await c.play(['/m/a/1.flac', '/m/a/2.flac']);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Albums(c: c),
      ),
    );
    await tester.pump();
    calls.clear();
    await tester.drag(find.text('One'), const Offset(-400, 0));
    await tester.pumpAndSettle();
    expect([for (final m in calls) '${m.method} ${m.arguments}'], ['skipTo {index: 1}']);
    expect(find.byType(NowPlaying), findsNothing); // a swipe isn't a tap
    calls.clear();
    await tester.drag(find.text('One'), const Offset(400, 0));
    await tester.pumpAndSettle();
    expect(calls.map((m) => m.method), ['seek']); // the first song: back to its start
    calls.clear();
    await tester.drag(find.text('One'), const Offset(-40, 0)); // a short swipe springs back
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(tester.getTopLeft(find.text('One')).dx, lessThan(400));
  });

  test("a card's quality is a dot and one plain word: Hi-res, Lossless, Compressed or Mixed", () {
    Album mk(String q, String fmt, [List<String> qs = const []]) => Album(
      dir: '/x',
      artist: 'a',
      title: 't',
      year: '',
      quality: q,
      fmt: fmt,
      rate: '',
      colour: '',
      size: 0,
      tracks: [for (final x in qs) Track('/x/1', '1', 1, quality: x)],
    );
    expect(cardQuality(mk('lossless', 'FLAC 16/44.1'), null), (dot: 'good', word: 'Lossless'));
    expect(cardQuality(mk('hires', 'FLAC 24/96'), null), (dot: 'good', word: 'Hi-res'));
    expect(cardQuality(mk('lossy', 'MP3 320'), null), (dot: 'grey', word: 'Compressed'));
    expect(cardQuality(mk('lossy', 'AAC 256'), null), (dot: 'grey', word: 'Compressed'));
    expect(cardQuality(mk('lossy', 'MP3 320', ['lossless', 'lossy']), null), (dot: 'grey', word: 'Mixed'));
    expect(cardQuality(mk('hires', 'FLAC 24/96', ['hires', 'lossless']), null), (dot: 'good', word: 'Hi-res'));
    // the source label stays on the album's page; what the check found sets the word
    expect(cardQuality(mk('lossless', 'FLAC 16/44.1'), const AlbumLabel(label: 'CD')), (dot: 'good', word: 'Lossless'));
    expect(cardQuality(mk('hires', 'FLAC 24/96'), const AlbumLabel(verdict: 'upsampled')), (
      dot: 'good',
      word: 'Lossless',
    ));
    expect(cardQuality(mk('hires', 'FLAC 24/96'), const AlbumLabel(verdict: 'padded')), (
      dot: 'good',
      word: 'Lossless',
    ));
    expect(cardQuality(mk('lossless', 'FLAC 16/44.1'), const AlbumLabel(verdict: 'lossy_source')), (
      dot: 'grey',
      word: 'Compressed',
    ));
  });

  // No dark mode on the phone: no Settings › Appearance, the screens light
  // whatever the system's setting; only an album without a cover follows it, as desktop's NO_COVER
  testWidgets('no dark mode: no Appearance in Settings, and the screens stay light with the system dark', (
    tester,
  ) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final c = Collection()..library = Library('', [album('Nina Simone', 'Pastel Blues', 'hires')]);
    await tester.pumpWidget(FlacmnApp(c: c));
    expect(
      tester.widgetList<CustomPaint>(find.byType(CustomPaint)).map((p) => p.painter).whereType<Watercolor>(),
      isEmpty,
    ); // paper, not charcoal
    expect(Theme.of(tester.element(find.text('Albums'))).brightness, Brightness.light);
    expect(tester.widget<Text>(find.text('Albums')).style!.color, ink);
    expect(noCoverTrace, ink); // the no-cover tile follows the system, as desktop's
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Appearance'), findsNothing);
    expect(find.text('Dark'), findsNothing);
  });

  testWidgets("paper with nothing queued: no most played album's colour, and wash.txt forgotten", (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flacmn_audio'),
      (call) async => null,
    );
    final support = Directory.systemTemp.createTempSync('support');
    addTearDown(() => support.deleteSync(recursive: true));
    final kept = File('${support.path}/wash.txt')..writeAsStringSync('#5c53a2');
    final c = Collection(support: support.path)..library = Library('', [album('Nina Simone', 'Pastel Blues', 'hires')]);
    await tester.runAsync(c.loadWash); // real files: out of the test's fake time
    expect(c.washTrace, '#5c53a2'); // a launch opens in the last wash at once
    c.history = [(path: '/m/a/1.flac', at: DateTime(2026, 11, 1))]; // played before: the most played
    await tester.runAsync(c.restoreQueue); // nothing was left queued
    await tester.runAsync(() async {
      expect(c.washTrace, isNull); // paper
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    expect(kept.existsSync(), isFalse); // so the next launch doesn't open in it either
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Home(c: c),
      ),
    );
    expect(
      tester.widgetList<CustomPaint>(find.byType(CustomPaint)).map((p) => p.painter).whereType<Watercolor>(),
      isEmpty,
    );
    // something queued: its album's wash, kept; played to the end it stays until the queue is emptied
    await c.play(['/m/a/1.flac']);
    expect(c.washTrace, ''); // its album's colour: this one has no cover
    c.queue = [];
    expect(c.washTrace, isNull);
  });
}

Finder byGlyph(Glyph g) => find.byWidgetPredicate((w) => w is SpcIcon && w.glyph == g);
