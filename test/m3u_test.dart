// Playlists in and out as M3U8 : the parsing, matching an M3U's lines to the library's
// songs, and the exported text.
import 'dart:convert';
import 'dart:io';

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/app/screens.dart';
import 'package:flacmn/app/theme.dart';
import 'package:flacmn/library/library.dart';
import 'package:flacmn/library/playlists.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const root = '/phone/Music';

final songs = <M3uSong>[
  (path: '$root/Nina Simone/Pastel Blues/01 - Be My Husband.flac', artist: 'Nina Simone', title: 'Be My Husband'),
  (path: '$root/Nina Simone/Pastel Blues/02 - Nobody.flac', artist: 'Nina Simone', title: 'Nobody'),
  (path: '$root/Björk/Debut/01.flac', artist: 'Björk', title: 'Human Behaviour'),
  (path: '$root/Björk/Post/01.flac', artist: 'Björk', title: 'Army of Me'),
  (path: '$root/Sigur Rós/( )/Untitled #1.flac', artist: 'Sigur Rós', title: 'Untitled #1'),
];

void main() {
  group('parseM3u', () {
    test('#EXTINF goes with the next line; other # lines skipped', () {
      final e = parseM3u(
        '#EXTM3U\n#PLAYLIST:Mine\n#EXTINF:183,Nina Simone - Be My Husband\n'
        'Nina Simone/Pastel Blues/01 - Be My Husband.flac\n\n#EXTGRP:x\nplain.flac\n',
      );
      expect(e, hasLength(2));
      expect(e[0], (
        location: 'Nina Simone/Pastel Blues/01 - Be My Husband.flac',
        artist: 'Nina Simone',
        title: 'Be My Husband',
        seconds: 183,
      ));
      expect(e[1], (location: 'plain.flac', artist: '', title: '', seconds: -1));
    });

    test('CRLF, attributes before the comma, a title with a dash and a comma, no artist', () {
      final e = parseM3u(
        '#EXTM3U\r\n#EXTINF:-1 tvg-id="x",AC - DC - Back, in Black\r\nC:\\Music\\a.flac\r\n'
        '#EXTINF:12,Just a title\r\nb.flac\r\n',
      );
      expect(e[0].seconds, -1);
      expect((e[0].artist, e[0].title), ('AC', 'DC - Back, in Black'));
      expect(e[0].location, r'C:\Music\a.flac');
      expect((e[1].artist, e[1].title, e[1].seconds), ('', 'Just a title', 12));
    });

    test('UTF-8 with a BOM, and Latin-1 in an old .m3u', () {
      expect(decodeM3u([0xEF, 0xBB, 0xBF, ...utf8.encode('Björk.flac')]), 'Björk.flac');
      expect(decodeM3u(latin1.encode('Björk.flac')), 'Björk.flac');
    });

    test('a name from the file', () {
      expect(m3uName('/tmp/Inbox/Road trip.m3u8'), 'Road trip');
      expect(m3uName('Old.M3U'), 'Old');
      expect(m3uFileName('AC/DC: best?'), 'AC-DC- best-.m3u8');
      expect(m3uFileName(''), 'Playlist.m3u8');
    });
  });

  group('M3uMatcher', () {
    final m = M3uMatcher(songs);
    String? find(String location, {String artist = '', String title = ''}) =>
        m.find((location: location, artist: artist, title: title, seconds: -1));

    test('a path relative to the music folder, to the playlist, absolute, as a URL, with backslashes', () {
      const want = '$root/Nina Simone/Pastel Blues/01 - Be My Husband.flac';
      expect(find('Nina Simone/Pastel Blues/01 - Be My Husband.flac'), want);
      expect(find('../Music/Nina Simone/Pastel Blues/01 - Be My Husband.flac'), want);
      expect(find('/Users/someone/Music/Nina Simone/Pastel Blues/01 - Be My Husband.flac'), want);
      expect(find('file:///Users/someone/Music/Nina%20Simone/Pastel%20Blues/01%20-%20Be%20My%20Husband.flac'), want);
      expect(find(r'D:\Music\Nina Simone\Pastel Blues\01 - Be My Husband.flac'), want);
      expect(find('file:///D:/Music/Nina%20Simone/Pastel%20Blues/01%20-%20Be%20My%20Husband.flac'), want);
      expect(find('Nina%20Simone/Pastel%20Blues/01%20-%20Be%20My%20Husband.flac'), want);
    });

    test('case and accents folded, as written in NFD', () {
      expect(find('bjo\u0308rk/debut/01.flac'), '$root/Björk/Debut/01.flac');
      expect(find('Sigur Rós/( )/Untitled #1.flac'), '$root/Sigur Rós/( )/Untitled #1.flac');
    });

    test('the folder decides between files of one name', () {
      expect(find('Björk/Post/01.flac'), '$root/Björk/Post/01.flac');
      expect(find('Music/Post/01.flac'), '$root/Björk/Post/01.flac');
    });

    test('a name many songs share needs the #EXTINF', () {
      expect(find('01.flac'), isNull);
      expect(find('Other/Album/01.flac', artist: 'Björk', title: 'Army of Me'), '$root/Björk/Post/01.flac');
    });

    test('another format of the same song (the desktop sent AAC) matches by name', () {
      expect(
        find('Nina Simone/Pastel Blues (AAC 256)/02 - Nobody.m4a'),
        '$root/Nina Simone/Pastel Blues/02 - Nobody.flac',
      );
    });

    test('by #EXTINF artist and title when the path is no help', () {
      expect(
        find('/elsewhere/x.mp3', artist: 'NINA SIMONE', title: 'nobody'),
        '$root/Nina Simone/Pastel Blues/02 - Nobody.flac',
      );
      expect(find('/elsewhere/x.mp3', title: 'Human Behaviour'), '$root/Björk/Debut/01.flac');
      expect(find('/elsewhere/x.mp3', artist: 'Someone', title: 'Nobody'), isNull);
    });

    test('a single file of the name the #EXTINF contradicts is not taken', () {
      expect(find('Else/02 - Nobody.flac', artist: 'X', title: 'Somebody'), isNull);
    });

    test('web addresses and songs not here are not found', () {
      expect(find('https://example.org/stream.mp3'), isNull);
      expect(find('Nobody/Nothing/99 - None.flac'), isNull);
    });
  });

  group('export', () {
    test('a path relative to its music folder, or its album folder as the computer named it', () {
      const docs = '/app/Documents', into = '$docs/From flacmn', stream = '/app/Support/stream';
      const folders = [docs, '/picked/Music', '/picked/Music/Jazz'];
      expect(
        m3uPath('$into/Nina Simone/Pastel Blues/01.flac', folders: folders, into: into, stream: stream),
        'Nina Simone/Pastel Blues/01.flac',
      );
      expect(m3uPath('$docs/Copied/Album/01.flac', folders: folders, into: into), 'Copied/Album/01.flac');
      expect(m3uPath('/picked/Music/Jazz/Miles/Kind of Blue/01.flac', folders: folders), 'Miles/Kind of Blue/01.flac');
      expect(m3uPath('$stream/abc123/Björk/Post/01.flac', folders: folders, stream: stream), 'Björk/Post/01.flac');
      expect(m3uPath('/nowhere/x.flac', folders: folders), '/nowhere/x.flac');
    });

    test('the text: #EXTM3U, the name, #EXTINF with seconds and "Artist - Title", a gone song by its path only', () {
      final text = m3uText('Mine', [
        (path: 'Nina Simone/Pastel Blues/01 - Be My Husband.flac', song: songs[0], seconds: 182.6),
        (path: 'Gone/Album/03.flac', song: null, seconds: -1),
        (path: 'x.flac', song: (path: 'x', artist: '', title: 'Line\nbreak'), seconds: 3),
      ]);
      expect(
        text,
        '#EXTM3U\n#PLAYLIST:Mine\n#EXTINF:183,Nina Simone - Be My Husband\n'
        'Nina Simone/Pastel Blues/01 - Be My Husband.flac\nGone/Album/03.flac\n#EXTINF:3,Line break\nx.flac\n',
      );
    });

    test('what is exported imports back to the same songs', () {
      final text = m3uText('Back', [
        for (final s in songs) (path: m3uPath(s.path, folders: const [root]), song: s, seconds: 60),
      ]);
      final m = M3uMatcher(songs);
      expect([for (final e in parseM3u(text)) m.find(e)], [for (final s in songs) s.path]);
    });
  });

  test('Collection: an import makes a playlist of the songs found, an export writes their paths', () {
    final dir = Directory.systemTemp.createTempSync('m3u');
    addTearDown(() => dir.deleteSync(recursive: true));
    final c = Collection(support: dir.path)
      ..folders = [root]
      ..library = Library('', [
        Album(
          dir: '$root/Nina Simone/Pastel Blues',
          artist: 'Nina Simone',
          title: 'Pastel Blues',
          year: '1965',
          quality: 'lossless',
          fmt: 'FLAC 16/44.1',
          rate: '',
          colour: '#000000',
          size: 1,
          tracks: const [
            Track('$root/Nina Simone/Pastel Blues/01 - Be My Husband.flac', 'Be My Husband', 183),
            Track('$root/Nina Simone/Pastel Blues/02 - Nobody.flac', 'Nobody', 200),
          ],
        ),
      ]);
    final r = c.importM3u(
      'Trip',
      '#EXTM3U\nNina Simone/Pastel Blues/02 - Nobody.flac\nmissing.flac\n'
          '#EXTINF:183,Nina Simone - Be My Husband\nC:\\old\\path.flac\n',
    );
    expect((r.found, r.total), (2, 3));
    expect(r.pl!.name, 'Trip');
    expect(r.pl!.tracks, [
      '$root/Nina Simone/Pastel Blues/02 - Nobody.flac',
      '$root/Nina Simone/Pastel Blues/01 - Be My Husband.flac',
    ]);
    expect(
      c.m3uOf(r.pl!),
      '#EXTM3U\n#PLAYLIST:Trip\n#EXTINF:200,Nina Simone - Nobody\n'
      'Nina Simone/Pastel Blues/02 - Nobody.flac\n#EXTINF:183,Nina Simone - Be My Husband\n'
      'Nina Simone/Pastel Blues/01 - Be My Husband.flac\n',
    );
    final none = c.importM3u('Empty', 'nothing.flac\n');
    expect((none.pl, none.found, none.total), (null, 0, 1));
  });

  Collection withNina() => Collection()
    ..folders = [root]
    ..library = Library('', [
      Album(
        dir: '$root/Nina Simone/Pastel Blues',
        artist: 'Nina Simone',
        title: 'Pastel Blues',
        year: '1965',
        quality: 'lossless',
        fmt: 'FLAC 16/44.1',
        rate: '',
        colour: '#5C53A2',
        size: 1,
        tracks: const [Track('$root/Nina Simone/Pastel Blues/01 - Be My Husband.flac', 'Be My Husband', 183)],
      ),
    ]);

  testWidgets('Playlists › Import playlist: a file from Files becomes a playlist, and says how many were found', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('m3u');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/Road trip.m3u8')
      ..writeAsStringSync('#EXTM3U\nNina Simone/Pastel Blues/01 - Be My Husband.flac\nGone/x.flac\n');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flacmn_audio'),
      (call) async => call.method == 'pickPlaylist' ? file.path : null,
    );
    final c = withNina();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Playlists(c: c),
      ),
    );
    await tester.runAsync(() async {
      await tester.tap(find.text('Import playlist'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(c.playlists.map((pl) => pl.name), ['Liked songs', 'Road trip']);
    expect(find.text('1 of 2 songs found'), findsOneWidget);
    expect(find.text('Road trip'), findsWidgets); // its page is open
  });

  testWidgets("a playlist's … › Export hands an M3U8 to the share sheet; not offered when it's empty", (tester) async {
    final dir = Directory.systemTemp.createTempSync('m3u');
    addTearDown(() => dir.deleteSync(recursive: true));
    String? shared;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(const MethodChannel('flacmn_audio'), (call) async {
        if (call.method == 'exportFile') shared = File((call.arguments as Map)['path'] as String).readAsStringSync();
        return call.method == 'exportFile' ? true : null;
      })
      ..setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (call) async => dir.path);
    final c = withNina();
    final empty = c.newPlaylist('Empty');
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: PlaylistScreen(c: c, pl: empty),
      ),
    );
    await tester.tap(find.byTooltip('More for Empty'));
    await tester.pumpAndSettle();
    expect(find.text('Export'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    final pl = c.liked;
    c.setLiked('$root/Nina Simone/Pastel Blues/01 - Be My Husband.flac', true);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: PlaylistScreen(c: c, pl: pl),
      ),
    );
    await tester.tap(find.byTooltip('More for Liked songs'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Export'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(
      shared,
      '#EXTM3U\n#PLAYLIST:Liked songs\n#EXTINF:183,Nina Simone - Be My Husband\n'
      'Nina Simone/Pastel Blues/01 - Be My Husband.flac\n',
    );
    expect(File('${dir.path}/export/Liked songs.m3u8').existsSync(), isTrue);
  });
}
