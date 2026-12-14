// The screens as one sheet, for design review: every screen at 390 x 844 with an
// in-memory library, the bundled fonts, the paper grain and a stand-in status bar. Not part of the suite: copy it
// into test/_shots/, run `flutter test test/_shots/mockups_test.dart --update-goldens`, take all.png, and delete
// test/_shots again.

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/app/screens.dart';
import 'package:flacmn/app/theme.dart';
import 'package:flacmn/library/library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> font(String family, List<String> files) async {
  final l = FontLoader(family);
  for (final f in files) {
    l.addFont(rootBundle.load(f));
  }
  await l.load();
}

const w = 390.0, h = 844.0, gap = 40.0, label = 44.0;

void main() {
  testWidgets('all screens', (tester) async {
    await font('Heros', ['assets/fonts/texgyreheros-regular.otf', 'assets/fonts/texgyreheros-bold.otf']);
    await font('Plex Mono', ['assets/fonts/IBMPlexMono-Medium.otf']);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flacmn_audio'),
      (call) async => null,
    );
    final list = [
      (
        'Abbey Road',
        'The Beatles',
        '1969',
        '#3A6EB0',
        ['Come Together', 'Something', 'Maxwell’s Silver Hammer', 'Oh! Darling'],
      ),
      ('Blue Train', 'John Coltrane', '1957', '#1F4F8F', ['Blue Train', 'Moment’s Notice', 'Locomotion']),
      (
        'Kind of Blue',
        'Miles Davis',
        '1959',
        '#2F7F6A',
        ['So What', 'Freddie Freeloader', 'Blue in Green', 'All Blues', 'Flamenco Sketches'],
      ),
      (
        'Pastel Blues',
        'Nina Simone',
        '1965',
        '#B0563A',
        ['Be My Husband', 'Nobody’s Fault but Mine', 'Trouble in Mind'],
      ),
      ('Sunday at the Village Vanguard', 'Bill Evans Trio', '1961', '#7A5BA8', ['Gloria’s Step', 'My Man’s Gone Now']),
      ('The Köln Concert', 'Keith Jarrett', '1975', '#8A7A5C', ['Part I', 'Part IIa', 'Part IIb', 'Part IIc']),
      ('Voodoo', 'D’Angelo', '2000', '#C08A1E', ['Playa Playa', 'Devil’s Pie', 'Left & Right']),
      ('Waltz for Debby', 'Bill Evans Trio', '1962', '#D9C9A0', ['My Foolish Heart', 'Waltz for Debby']),
      ('Sketches of Spain', 'Miles Davis', '1960', '#A8432F', ['Concierto de Aranjuez', 'Will o’ the Wisp']),
    ];
    final albums = [
      for (final (i, (t, a, y, col, songs)) in list.indexed)
        Album(
          dir: '/m/$i',
          artist: a,
          title: t,
          year: y,
          quality: i == 1
              ? 'hires'
              : i == 6
              ? 'lossy'
              : 'lossless',
          fmt: i == 1
              ? 'FLAC 24/192'
              : i == 6
              ? 'AAC 256'
              : 'FLAC 16/44.1',
          rate: '',
          colour: col,
          trace: col,
          size: 1,
          added: 1000 - i,
          tracks: [for (final (j, s) in songs.indexed) Track('/m/$i/$j.flac', s, 180.0 + 37 * j)],
        ),
    ];
    final c = Collection()..library = Library('', albums);
    final t = DateTime(2026, 11, 2);
    c.history = [
      for (final (i, n) in [(2, 6), (0, 4), (3, 3), (5, 2), (1, 1)])
        for (var k = 0; k < n; k++) (path: '/m/$i/0.flac', at: t),
    ];
    c.newPlaylist('Late night');
    c.newPlaylist('Sunday morning');
    await c.play([for (final tr in albums[2].tracks) tr.path, albums[0].tracks[0].path, albums[3].tracks[1].path]);

    final screens = <(String, Widget)>[
      ('Home', Home(c: c)),
      ('Albums', Albums(c: c)),
      ('Artists', Artists(c: c)),
      ('An album', AlbumScreen(c: c, album: albums[2])),
      ('Now playing', NowPlaying(c: c)),
      ('Up Next', UpNext(c: c)),
      ('Playlists', Playlists(c: c)),
      ('Search', Search(c: c)),
      ('Settings', SettingsScreen(c: c)),
    ];
    const cols = 3;
    final rows = (screens.length / cols).ceil();
    final sheet = Size(cols * w + (cols + 1) * gap, rows * (h + label) + (rows + 1) * gap);
    tester.view.physicalSize = sheet * 2;
    tester.view.devicePixelRatio = 2;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ColoredBox(
          color: const Color(0xFFE9E6DE),
          child: Stack(
            children: [
              for (final (i, (name, screen)) in screens.indexed)
                Positioned(
                  left: gap + (i % cols) * (w + gap),
                  top: gap + (i ~/ cols) * (h + label + gap),
                  width: w,
                  height: h + label,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        height: label,
                        child: Text(
                          name,
                          style: const TextStyle(fontFamily: 'Plex Mono', fontSize: 15, color: Color(0xFF2E2E33)),
                        ),
                      ),
                      SizedBox(
                        width: w,
                        height: h,
                        child: ClipRect(
                          child: MediaQuery(
                            data: const MediaQueryData(
                              size: Size(w, h),
                              devicePixelRatio: 2,
                              padding: EdgeInsets.only(top: 47, bottom: 34),
                              viewPadding: EdgeInsets.only(top: 47, bottom: 34),
                            ),
                            child: Stack(
                              children: [
                                MaterialApp(theme: theme(), debugShowCheckedModeBanner: false, home: screen),
                                const Positioned(top: 0, left: 0, right: 0, height: 47, child: _StatusBar()),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    // Albums scrolled a little, so the bands run under the status bar
    final lists = find.byType(ListView);
    if (lists.evaluate().length > 1) await tester.drag(lists.at(1), const Offset(0, -110));
    await tester.pump(const Duration(seconds: 1));
    await expectLater(find.byType(Directionality).first, matchesGoldenFile('all.png'));
  });
}

/// A stand-in for iOS's status bar, drawn for the mockup only.
class _StatusBar extends StatelessWidget {
  const _StatusBar();
  @override
  Widget build(BuildContext context) {
    const k = Color(0xFF0F0D1A);
    const st = TextStyle(fontFamily: 'Heros', fontWeight: FontWeight.w700, color: k, decoration: TextDecoration.none);
    return Padding(
      padding: const EdgeInsets.fromLTRB(48, 14, 30, 0),
      child: Row(
        children: [
          Text('9:41', style: st.copyWith(fontSize: 17)),
          const Spacer(),
          for (final hh in [4.0, 6.5, 9.0, 11.5]) ...[
            Container(
              width: 3,
              height: hh,
              decoration: BoxDecoration(color: k, borderRadius: BorderRadius.circular(1)),
            ),
            const SizedBox(width: 1.5),
          ],
          const SizedBox(width: 5),
          Text('5G', style: st.copyWith(fontSize: 13)),
          const SizedBox(width: 7),
          Container(
            width: 25,
            height: 12,
            padding: const EdgeInsets.all(1.5),
            decoration: BoxDecoration(
              border: Border.all(color: k.withValues(alpha: 0.4)),
              borderRadius: BorderRadius.circular(3.5),
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: 0.8,
                child: Container(
                  decoration: BoxDecoration(color: k, borderRadius: BorderRadius.circular(2)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
