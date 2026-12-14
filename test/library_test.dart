// The same cases as flacmn deck's tests/test_library.py, so both apps read a library the same way.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flacmn/library/flac.dart';
import 'package:flacmn/library/library.dart';
import 'package:flacmn/library/rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// A FLAC file's metadata blocks (no audio frames): enough for the header reader (`flac_bytes` in conftest.py).
/// [more] adds comments after [tags], a key again if need be (two GENRE values).
Uint8List flacBytes({
  int sr = 44100,
  int bps = 16,
  double seconds = 10,
  Map<String, String> tags = const {},
  List<(String, String)> more = const [],
  List<int>? picture,
}) {
  final total = (sr * seconds).toInt();
  final si = Uint8List(34);
  si[10] = (sr >> 12) & 0xFF;
  si[11] = (sr >> 4) & 0xFF;
  si[12] = ((sr & 0xF) << 4) | ((2 - 1) << 1) | (((bps - 1) >> 4) & 1);
  si[13] = (((bps - 1) & 0xF) << 4) | ((total ~/ 4294967296) & 0xF);
  ByteData.sublistView(si).setUint32(14, total & 0xFFFFFFFF);
  final blocks = <(int, List<int>)>[(0, si)];
  List<int> le(int v) => (ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List();
  List<int> be(int v) => (ByteData(4)..setUint32(0, v)).buffer.asUint8List();
  final vendor = utf8.encode('test');
  final vc = <int>[...le(vendor.length), ...vendor, ...le(tags.length + more.length)];
  for (final (k, v) in [...tags.entries.map((e) => (e.key, e.value)), ...more]) {
    final e = utf8.encode('$k=$v');
    vc.addAll([...le(e.length), ...e]);
  }
  blocks.add((4, vc));
  if (picture != null) {
    final mime = utf8.encode('image/png');
    blocks.add((
      6,
      [
        ...be(3),
        ...be(mime.length),
        ...mime,
        ...be(0),
        ...be(1),
        ...be(1),
        ...be(24),
        ...be(0),
        ...be(picture.length),
        ...picture,
      ],
    ));
  }
  final out = <int>[...latin1.encode('fLaC')];
  for (var i = 0; i < blocks.length; i++) {
    final (typ, data) = blocks[i];
    out.addAll([
      (i == blocks.length - 1 ? 0x80 : 0) | typ,
      (data.length >> 16) & 0xFF,
      (data.length >> 8) & 0xFF,
      data.length & 0xFF,
      ...data,
    ]);
  }
  return Uint8List.fromList(out);
}

void write(String path, List<int> bytes) {
  Directory(p.dirname(path)).createSync(recursive: true);
  File(path).writeAsBytesSync(bytes);
}

/// Artist/Album folders: a hi-res album, and a CD album split into disc folders (the `music` fixture).
String music(Directory tmp) {
  final root = p.join(tmp.path, 'music');
  final a = p.join(root, 'Nina Simone', 'Pastel Blues');
  for (final (n, title) in [(1, 'Be My Husband'), (2, 'Nobody Knows You')]) {
    write(
      p.join(a, '0$n - $title.flac'),
      flacBytes(
        sr: 96000,
        bps: 24,
        seconds: 200.0 + n,
        tags: {'ARTIST': 'Nina Simone', 'ALBUM': 'Pastel Blues', 'DATE': '1965', 'TITLE': title, 'TRACKNUMBER': '$n'},
      ),
    );
  }
  write(p.join(a, '._01 - Be My Husband.flac'), utf8.encode('AppleDouble junk'));
  final b = p.join(root, 'The Beatles', 'White Album');
  for (final d in [1, 2]) {
    for (final n in [1, 2]) {
      write(
        p.join(b, 'CD$d', '0$n.flac'),
        flacBytes(
          seconds: 120,
          tags: {
            'ALBUMARTIST': 'The Beatles ',
            'ALBUM': 'The Beatles',
            'TITLE': 'Song $d-$n',
            'TRACKNUMBER': '$n',
            'DISCNUMBER': '$d',
          },
        ),
      );
    }
  }
  write(p.join(b, 'cover.png'), utf8.encode('not really a png'));
  return root;
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('flacmn'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('reads a FLAC header', () {
    final path = p.join(tmp.path, 'x.flac');
    write(
      path,
      flacBytes(
        sr: 96000,
        bps: 24,
        seconds: 12.5,
        tags: {'title': 'Hi', 'ARTIST': ' Someone '},
        picture: utf8.encode('PNGDATA'),
      ),
    );
    final m = readFlac(path)!;
    expect((m.info!.sr, m.info!.bps, m.info!.dur), (96000, 24, 12.5));
    expect(m.tags['TITLE'], 'Hi');
    expect(m.tags['ARTIST'], 'Someone');
    expect(m.pic!.type, 3);
    final bytes = File(path).readAsBytesSync();
    expect(utf8.decode(bytes.sublist(m.pic!.offset, m.pic!.offset + m.pic!.length)), 'PNGDATA');
  });

  test("a compilation's songs keep their own artists; an album's own songs don't repeat it", () async {
    final root = p.join(tmp.path, 'music');
    final comp = p.join(root, 'Various', 'Mix');
    for (final (n, artist) in [(1, 'Björk'), (2, 'Aphex Twin')]) {
      write(
        p.join(comp, '0$n.flac'),
        flacBytes(
          tags: {
            'ALBUMARTIST': 'Various Artists',
            'ALBUM': 'Mix',
            'ARTIST': artist,
            'TITLE': 'Song $n',
            'TRACKNUMBER': '$n',
          },
        ),
      );
    }
    write(
      p.join(root, 'Bjork', 'Debut', '01.flac'),
      flacBytes(tags: {'ALBUMARTIST': 'Björk', 'ARTIST': 'bjork', 'ALBUM': 'Debut', 'TITLE': 'Human Behaviour'}),
    );
    final cache = p.join(tmp.path, 'cache', 'lib.json');
    for (final lib in [await Library.scan(root, cachePath: cache), await Library.scan(root, cachePath: cache)]) {
      Album named(String t) => lib.albums.firstWhere((a) => a.title == t);
      final mix = named('Mix'), debut = named('Debut');
      expect([for (final t in mix.tracks) t.by(mix)], ['Björk', 'Aphex Twin']); // read, then from the cache
      expect((debut.tracks.single.artist, debut.tracks.single.by(debut)), ('', 'Björk'));
    }
  });
  test('search finds partial words in any order, whatever the accents and capitals', () {
    Album al(String artist, String title, List<(String, String)> songs) => Album(
      dir: '/m/$title',
      artist: artist,
      title: title,
      year: '1969',
      quality: 'lossless',
      fmt: '',
      rate: '',
      colour: '',
      size: 1,
      tracks: [for (final (t, by) in songs) Track('/m/$title/$t.flac', t, 60, artist: by)],
    );
    final lib = Library('', [
      al('The Beatles', 'Abbey Road', [('Come Together', ''), ('Something', '')]),
      al('Björk', 'Debut', [('Human Behaviour', '')]),
      al('Various Artists', 'Mix', [('Joga', 'Bjork'), ('Windowlicker', 'Aphex Twin')]),
    ]);
    List<String> albums(String q) => [for (final i in lib.search(q).albums) lib.albums[i].title];
    List<String> songs(String q) => [for (final (a, t) in lib.search(q).songs) lib.albums[a].tracks[t].title];
    expect(albums('beat abb'), ['Abbey Road']); // two partial words, artist and title
    expect(albums('ROAD 1969'), ['Abbey Road']);
    expect([for (final (name, _) in lib.search('bjork').artists) name], ['Björk']);
    expect(songs('bjork'), ['Human Behaviour', 'Joga']); // the album's songs and a compilation's
    expect(songs('aphex window'), ['Windowlicker']);
    expect(songs('together beatles'), ['Come Together']);
    expect(lib.search('   ').albums, isEmpty);
    expect(lib.search('zzz').songs, isEmpty);
  });
  test('not a FLAC file', () {
    final path = p.join(tmp.path, 'x.flac');
    write(path, utf8.encode('ID3 something'));
    expect(readFlac(path), isNull);
  });

  test('a FLAC file with an ID3 tag in front is read past it; empty and cut-off files don\'t throw', () {
    final song = flacBytes(sr: 48000, bps: 24, seconds: 4, tags: {'TITLE': 'Behind ID3'});
    final id3 = [...latin1.encode('ID3'), 4, 0, 0, 0, 0, 1, 2, ...List.filled(130, 0)]; // syncsafe 130
    final path = p.join(tmp.path, 'id3.flac');
    write(path, [...id3, ...song]);
    final m = readFlac(path)!;
    expect((m.info!.sr, m.info!.bps, m.info!.dur, m.tags['TITLE']), (48000, 24, 4.0, 'Behind ID3'));

    write(path, []);
    expect(readFlac(path), isNull); // zero length
    write(path, song.sublist(0, 20));
    expect(readFlac(path), isNull); // cut off inside STREAMINFO
    final cut = song.sublist(0, song.length - 3); // cut off in the tags: the details stand
    write(path, cut);
    expect(readFlac(path)!.info!.sr, 48000);
  });

  test('scan groups discs and reads quality', () async {
    final root = music(tmp);
    final lib = await Library.scan(root, cachePath: p.join(tmp.path, 'cache', 'lib.json'));
    expect([for (final a in lib.albums) a.artist], ['The Beatles', 'Nina Simone']); // "The" ignored when sorting
    final [beatles, nina] = lib.albums;
    expect([for (final t in beatles.tracks) t.title], ['Song 1-1', 'Song 1-2', 'Song 2-1', 'Song 2-2']);
    expect([for (final t in beatles.tracks) t.disc], [1, 1, 2, 2]); // for the Disc headings (T8)
    expect(
      [
        for (final t in (await Library.scan(
          root,
          cachePath: p.join(tmp.path, 'cache', 'lib.json'),
        )).albums.first.tracks)
          t.disc,
      ],
      [1, 1, 2, 2],
    ); // and kept in the cache
    expect((beatles.quality, beatles.fmt), ('lossless', 'FLAC 16/44.1'));
    expect(beatles.cover!.toJson(), ['file', 'The Beatles/White Album/cover.png']);
    expect((nina.quality, nina.fmt, nina.year), ('hires', 'FLAC 24/96', '1965'));
    expect((nina.tracks[0].quality, nina.tracks[0].fmt), ('hires', 'FLAC 24/96')); // each song's own format
    expect(nina.tracks, hasLength(2)); // the ._ file is skipped
    expect(lib.byUri['Nina Simone/Pastel Blues/02 - Nobody Knows You.flac'], (1, 1));
    expect(nina.colour, matches(RegExp(r'^#[0-9A-Fa-f]{6}$')));
  });

  test('the cache is reused, and refreshed when files change', () async {
    final root = music(tmp);
    final cache = p.join(tmp.path, 'lib.json');
    expect((await Library.scan(root, cachePath: cache)).changed, 2);
    expect((await Library.scan(root, cachePath: cache)).changed, 0);
    final extra = p.join(root, 'Nina Simone', 'Pastel Blues', '03 - Tell Me More.flac');
    write(extra, flacBytes(sr: 96000, bps: 24, seconds: 100, tags: {'ALBUM': 'Pastel Blues', 'TITLE': 'Tell Me More'}));
    var lib = await Library.scan(root, cachePath: cache);
    expect(lib.changed, 1);
    expect(lib.albums[1].tracks, hasLength(3));
    File(extra).deleteSync();
    File(p.join(root, 'Nina Simone', 'Pastel Blues', '01 - Be My Husband.flac')).deleteSync();
    File(p.join(root, 'Nina Simone', 'Pastel Blues', '02 - Nobody Knows You.flac')).deleteSync();
    lib = await Library.scan(root, cachePath: cache);
    expect((lib.albums.length, lib.changed), (1, 1)); // a removed album counts
  });

  test('a cache file of the wrong shape is read past, not a failed scan', () async {
    final root = music(tmp);
    final cache = p.join(tmp.path, 'lib.json');
    for (final junk in ['{"version": $cacheVersion, "albums": []}', '[]']) {
      File(cache).writeAsStringSync(junk);
      final lib = await Library.scan(root, cachePath: cache);
      expect((lib.albums.length, lib.changed), (2, 2));
    }
  });

  test('the cache still fits when the whole folder moves (the Documents folder, after an update)', () async {
    final root = music(tmp);
    final cache = p.join(tmp.path, 'lib.json');
    final first = await Library.scan(root, cachePath: cache);
    expect(first.changed, 2);
    final moved = p.join(tmp.path, 'moved');
    Directory(root).renameSync(moved);
    final lib = await Library.scan(moved, cachePath: cache);
    expect(lib.changed, 0);
    expect([for (final a in lib.albums) a.toJson()], [for (final a in first.albums) a.toJson()]);
  });

  test('songs still in iCloud are listed apart, and the album shows once they arrive', () async {
    final root = p.join(tmp.path, 'm');
    write(p.join(root, 'A', 'One', '1.flac'), flacBytes(tags: {'ALBUM': 'One'}));
    write(p.join(root, 'A', 'One', '.2.flac.icloud'), utf8.encode('plist'));
    write(p.join(root, 'A', 'Two', '.1.flac.icloud'), utf8.encode('plist'));
    write(p.join(root, 'A', 'Two', '.cover.jpg.icloud'), utf8.encode('plist')); // not a song
    final cache = p.join(tmp.path, 'lib.json');
    var lib = await Library.scan(root, cachePath: cache);
    expect(lib.albums.map((a) => (a.title, a.tracks.length)), [('One', 1)]);
    expect(lib.cloud.map((x) => p.relative(x, from: root)).toList()..sort(), [
      p.join('A', 'One', '2.flac'),
      p.join('A', 'Two', '1.flac'),
    ]);
    expect(Library.combine([lib]).cloud, lib.cloud);
    File(p.join(root, 'A', 'Two', '.1.flac.icloud')).deleteSync(); // it downloaded
    write(p.join(root, 'A', 'Two', '1.flac'), flacBytes(tags: {'ALBUM': 'Two'}));
    lib = await Library.scan(root, cachePath: cache);
    expect(lib.albums.map((a) => a.title), ['One', 'Two']);
    expect(lib.cloud, hasLength(1));
    expect(iCloudPlaceholder('.icloud'), isNull);
    expect(iCloudPlaceholder('.x.icloud'), 'x');
  });

  test('embedded cover', () async {
    write(p.join(tmp.path, 'm', 'A', 'B', '1.flac'), flacBytes(picture: utf8.encode('IMG')));
    final lib = await Library.scan(p.join(tmp.path, 'm'));
    expect(lib.albums[0].cover!.kind, 'flac');
    expect(utf8.decode(loadCoverBytes(lib.root, lib.albums[0].cover)!), 'IMG');
  });

  test('cover colour comes from the colour reader', () async {
    final root = music(tmp);
    final lib = await Library.scan(root, colour: (bytes) async => '#123456');
    expect(lib.albums[0].colour, '#123456'); // the Beatles have a cover.png
    expect(lib.albums[1].colour, fallbackColour('Pastel Blues'));
  });

  test('folders combine into one library with absolute paths', () async {
    final a = await Library.scan(music(tmp));
    write(p.join(tmp.path, 'more', 'Aphex Twin', 'SAW', '1.flac'), flacBytes(tags: {'ALBUM': 'SAW'}));
    final b = await Library.scan(p.join(tmp.path, 'more'));
    final lib = Library.combine([a, b]);
    expect([for (final x in lib.albums) x.artist], ['Aphex Twin', 'The Beatles', 'Nina Simone']);
    expect(lib.albums[0].tracks[0].path, p.join(tmp.path, 'more', 'Aphex Twin', 'SAW', '1.flac'));
    expect(File(lib.albums[0].tracks[0].path).existsSync(), isTrue);
    expect(loadCoverBytes(lib.root, lib.albums[1].cover), isNotNull); // the Beatles' cover.png, by absolute path
  });

  test('one artist however the tags accent it, named as most albums spell it', () async {
    final root = p.join(tmp.path, 'm');
    for (final (dir, artist) in [
      ('Bjork/Debut', 'Björk'),
      ('Bjork/Post', 'Björk'),
      ('Bjork/Live', 'Bjork'),
      ('Aphex Twin/SAW', 'Aphex Twin'),
    ]) {
      write(p.join(root, dir, '1.flac'), flacBytes(tags: {'ARTIST': artist, 'ALBUM': p.basename(dir)}));
    }
    final lib = await Library.scan(root);
    expect([for (final (name, idx) in lib.artists()) (name, idx.length)], [('Aphex Twin', 1), ('Björk', 3)]);
  });

  test('recently added: the album whose files arrived last comes first, and the time is cached', () async {
    final root = p.join(tmp.path, 'm');
    write(p.join(root, 'A', 'Old', '1.flac'), flacBytes(tags: {'ALBUM': 'Old'}));
    await Future<void>.delayed(const Duration(milliseconds: 1100)); // file times are in whole seconds
    write(p.join(root, 'B', 'New', '1.flac'), flacBytes(tags: {'ALBUM': 'New'}));
    final cache = p.join(tmp.path, 'lib.json');
    var lib = await Library.scan(root, cachePath: cache);
    expect([for (final i in lib.recentlyAdded()) lib.albums[i].title], ['New', 'Old']);
    lib = await Library.scan(root, cachePath: cache); // from the cache
    expect(lib.changed, 0);
    expect([for (final i in lib.recentlyAdded()) lib.albums[i].title], ['New', 'Old']);
  });

  test('albums A to Z: case, "The", leading punctuation and numbers', () {
    final titles = ['the Wall', '"Heroes"', '10 Songs', '2 Songs', 'abbey Road', 'Blue'];
    final albums = [
      for (final t in titles)
        Album(
          dir: t,
          artist: 'X',
          title: t,
          year: '',
          quality: 'lossless',
          fmt: 'FLAC',
          rate: '',
          colour: '#000000',
          size: 0,
        ),
    ];
    final lib = Library('/', albums);
    expect(
      [for (final i in lib.titleOrder()) lib.albums[i].title],
      ['2 Songs', '10 Songs', 'abbey Road', 'Blue', '"Heroes"', 'the Wall'],
    );
  });

  test('labels match the player', () {
    expect(formatLabel('FLAC', sr: 44100, bps: 16), 'FLAC 16/44.1');
    expect(formatLabel('FLAC', sr: 88200, bps: 24), 'FLAC 24/88.2');
    expect(formatLabel('M4A', sr: 44100, bps: 16, kbps: 900), 'ALAC 16/44.1');
    expect(formatLabel('MP3', kbps: 320), 'MP3 320');
    expect(qualityOf('M4A', kbps: 256), 'lossy');
    expect(qualityOf('M4A', sr: 44100, bps: 16, kbps: 480, codec: 'alac'), 'lossless'); // a quiet ALAC album
    expect(rateLabel(1411200 * 60 ~/ 8, 60), '~1,411 kbps');
    expect(rateLabel(52 * 1048576, 0), '52 MB');
    expect(cleanTrackName('01 - Be My Husband.flac'), 'Be My Husband');
    expect(coverColourFromRgba([255, 0, 0, 255, 255, 0, 0, 255]), '#ff0000');
    // the scope colour, as desktop flacmn picks it: the common colourful box wins over a bigger grey area
    List<int> px(int n, List<int> rgb) => [for (var i = 0; i < n; i++) ...rgb, 255];
    expect(
      scopeColourFromRgba([
        ...px(3000, [40, 40, 40]),
        ...px(1096, [200, 30, 30]),
      ]),
      '#c81e1e',
    );
    expect(scopeColourFromRgba(px(4096, [60, 60, 70])), '#3c3c46'); // black and white: its dark shade
    expect(scopeColourFromRgba(px(4096, [250, 200, 200])), isNot('#fac8c8')); // too light: taken to 50% lightness
    expect(scopeColourFromRgba(px(4096, [250, 250, 250])), isNull); // nothing to go on
  });

  // ---- browse by genre and year, every song, sorting, compilations ----

  test('GENRE: every value of a FLAC file, "Rock; Pop" in one, and ID3 numbers', () {
    final path = p.join(tmp.path, 'g.flac');
    write(path, flacBytes(tags: {'GENRE': 'Jazz', 'ARTIST': 'A'}, more: [('ARTIST', 'B'), ('genre', 'Soul')]));
    final m = readFlac(path)!;
    expect(m.tags['ARTIST'], 'A'); // other tags keep their first value
    expect(genresOf(m.tags['GENRE']), ['Jazz', 'Soul']);
    expect(genresOf('Rock; Pop'), ['Rock', 'Pop']);
    expect(genresOf('(17)'), ['Rock']);
    expect(genresOf('17'), ['Rock']);
    expect(genresOf('(17)(9)'), ['Rock', 'Metal']);
    expect(genresOf('(17)Hard Rock'), ['Hard Rock']); // the words win over the number
    expect(genresOf('jazz\nJazz\nJAZZ'), ['jazz']); // once, however capitalised
    expect(genresOf('(200)'), isEmpty); // past the list
    expect(genresOf(null), isEmpty);
    expect(genresOf(''), isEmpty);
  });

  test('compilations: Various Artists however spelt, the flag, or songs by several artists', () {
    String by(String? named, List<Map<String, String>> songs) => albumArtist(named, songs, orElse: () => 'first');
    for (final v in ['Various Artists', 'various', 'VA', 'V.A.', 'v.a', 'Various artists ']) {
      expect(isVarious(v), isTrue, reason: v);
      expect(by(v, const []), variousArtists, reason: v);
    }
    expect(isVarious('Vanessa'), isFalse);
    expect(
      by('Björk', [
        {'ARTIST': 'Aphex Twin'},
        {'ARTIST': 'Moby'},
      ]),
      'Björk',
    ); // the album artist wins
    expect(
      by(null, [
        {'ARTIST': 'A', 'COMPILATION': '1'},
        {'ARTIST': 'A'},
      ]),
      variousArtists,
    );
    expect(
      by(null, [
        {'ARTIST': 'A', 'COMPILATION': '0'},
        {'ARTIST': 'A'},
      ]),
      'first',
    );
    expect(
      by(null, [
        {'ARTIST': 'A'},
        {'ARTIST': 'B'},
        {'ARTIST': 'C'},
      ]),
      variousArtists,
    );
    expect(
      by(null, [
        {'ARTIST': 'A'},
        {'ARTIST': 'A'},
        {'ARTIST': 'B'},
      ]),
      'first',
    ); // A on most of them
    // guests don't make a compilation
    expect(
      by(null, [
        {'ARTIST': 'A feat. B'},
        {'ARTIST': 'A ft. C'},
        {'ARTIST': 'A (featuring D)'},
        {'ARTIST': 'E'},
      ]),
      'first',
    );
    expect(
      by(null, [
        {'ARTIST': 'A'},
      ]),
      'first',
    );
  });

  test('a scanned compilation is under Various Artists, its songs by their own; genres kept in the cache', () async {
    final root = p.join(tmp.path, 'music');
    final comp = p.join(root, 'Compilations', 'Mix');
    for (final (n, artist) in [(1, 'Björk'), (2, 'Aphex Twin'), (3, 'Moby')]) {
      write(
        p.join(comp, '0$n.flac'),
        flacBytes(
          tags: {
            'ALBUM': 'Mix',
            'ARTIST': artist,
            'TITLE': 'Song $n',
            'TRACKNUMBER': '$n',
            'GENRE': n == 3 ? 'Ambient' : 'Electronic',
          },
        ),
      );
    }
    write(
      p.join(root, 'Nina Simone', 'Pastel Blues', '01.flac'),
      flacBytes(
        tags: {'ARTIST': 'Nina Simone', 'ALBUM': 'Pastel Blues', 'TITLE': 'Be My Husband'},
        more: [('GENRE', 'Jazz'), ('GENRE', 'Blues')],
      ),
    );
    final cache = p.join(tmp.path, 'cache', 'lib.json');
    for (final lib in [await Library.scan(root, cachePath: cache), await Library.scan(root, cachePath: cache)]) {
      Album named(String t) => lib.albums.firstWhere((a) => a.title == t);
      final mix = named('Mix');
      expect(mix.artist, variousArtists);
      expect([for (final t in mix.tracks) t.by(mix)], ['Björk', 'Aphex Twin', 'Moby']);
      expect(mix.genres, ['Electronic', 'Ambient']);
      expect(named('Pastel Blues').genres, ['Jazz', 'Blues']);
      expect([for (final (name, _) in lib.artists()) name], ['Nina Simone', variousArtists]);
    }
  });

  Album al(
    String title, {
    String artist = 'X',
    String year = '',
    List<String> genres = const [],
    List<(String, String)> songs = const [],
  }) => Album(
    dir: '/m/$title',
    artist: artist,
    title: title,
    year: year,
    quality: 'lossless',
    fmt: 'FLAC',
    rate: '',
    colour: '#000000',
    size: 1,
    genres: genres,
    tracks: [for (final (t, by) in songs) Track('/m/$title/$t.flac', t, 60, artist: by)],
  );

  test('by year: the newest first, then A to Z, under decades; no year last', () {
    final lib = Library('/', [
      al('B', year: '1971'),
      al('A', year: '1979'),
      al('C', year: '2003'),
      al('D'),
      al('E', year: '1971-05-02'),
      al('F', year: 'n/a'),
    ]);
    expect([for (final i in lib.yearOrder()) lib.albums[i].title], ['C', 'A', 'B', 'E', 'D', 'F']);
    expect(
      [
        for (final (name, idx) in lib.decades()) '$name: ${[for (final i in idx) lib.albums[i].title].join(' ')}',
      ],
      ['2000s: C', '1970s: A B E', 'No year: D F'],
    );
    expect(Library('/', const []).decades(), isEmpty);
  });

  test('by genre: A to Z, one however capitalised, an album under each of its genres', () {
    final lib = Library('/', [
      al('Kind of Blue', genres: ['Jazz']),
      al('Pastel Blues', genres: ['jazz', 'Blues']),
      al('Debut', genres: ['Electronic']),
      al('Untagged'),
    ]);
    expect(
      [
        for (final (name, idx) in lib.genres()) '$name: ${[for (final i in idx) lib.albums[i].title].join(', ')}',
      ],
      ['Blues: Pastel Blues', 'Electronic: Debut', 'Jazz: Kind of Blue, Pastel Blues'],
    );
  });

  test('every song A to Z, then by artist; artists with the most albums first', () {
    final lib = Library('/', [
      al('Abbey Road', artist: 'The Beatles', songs: [('Something', ''), ('Because', '')]),
      al('Mix', artist: variousArtists, songs: [('Something', 'Aphex Twin'), ('The Answer', 'Moby')]),
      al('Help!', artist: 'The Beatles', songs: [('Yesterday', '')]),
    ]);
    expect(
      [
        for (final (a, t) in lib.songOrder())
          '${lib.albums[a].tracks[t].title}/${lib.albums[a].tracks[t].by(lib.albums[a])}',
      ],
      [
        'The Answer/Moby',
        'Because/The Beatles',
        'Something/Aphex Twin',
        'Something/The Beatles',
        'Yesterday/The Beatles',
      ],
    );
    expect(lib.songCount, 5);
    expect(
      [for (final (name, idx) in lib.artistsByCount()) (name, idx.length)],
      [('The Beatles', 2), (variousArtists, 1)],
    );
  });

  test('search: genres are words of an album; genre: keeps to a genre', () {
    final lib = Library('/', [
      al('Kind of Blue', artist: 'Miles Davis', genres: ['Jazz'], songs: [('So What', '')]),
      al('Debut', artist: 'Björk', genres: ['Electronic'], songs: [('Human Behaviour', '')]),
      al('Mix', artist: variousArtists, genres: ['Hip Hop', 'Electronic'], songs: [('Blue Song', 'Mint Royale')]),
    ]);
    List<String> albums(String q) => [for (final i in lib.search(q).albums) lib.albums[i].title];
    expect(albums('jazz'), ['Kind of Blue']);
    expect(albums('genre:electronic'), ['Debut', 'Mix']);
    expect(albums('genre:electronic blue'), isEmpty); // "blue" is no word of Debut's or Mix's
    expect(albums('genre:"hip hop"'), ['Mix']);
    expect(albums('genre:“hip hop”'), ['Mix']); // an iPhone keyboard's quotes
    expect(
      [for (final (a, t) in lib.search('genre:electronic blue').songs) lib.albums[a].tracks[t].title],
      ['Blue Song'],
    );
    expect([for (final (name, _) in lib.search('genre:jazz').artists) name], ['Miles Davis']);
    expect(lib.search('genre:').albums, isEmpty);
  });

  test('Various Artists comes last among the artists, after Z, and in Albums by artist', () {
    final lib = Library('/', [
      al('Mix', artist: variousArtists),
      al('Zoo', artist: 'Zola Jesus'),
      al('Post', artist: 'Björk'),
      al('Vespertine', artist: 'Björk'),
      al('Debut', artist: 'Vangelis'),
    ]);
    expect([for (final (name, _) in lib.artists()) name], ['Björk', 'Vangelis', 'Zola Jesus', variousArtists]);
    expect([for (final (name, _) in lib.artistsByCount()) name], ['Björk', 'Vangelis', 'Zola Jesus', variousArtists]);
    expect(
      [
        for (final (_, idx) in lib.artists())
          for (final i in idx) lib.albums[i].title,
      ],
      ['Post', 'Vespertine', 'Debut', 'Zoo', 'Mix'],
    );
  });
}
