import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/library/library.dart';
import 'package:flacmn/library/playlists.dart';
import 'package:flacmn_audio/flacmn_audio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'library_test.dart' show flacBytes, write;

Album album(String title, List<String> songs) => Album(
    dir: '/m/$title', artist: 'A', title: title, year: '', quality: 'lossless', fmt: 'FLAC 16/44.1', rate: '',
    colour: '#5C53A2', size: 1, tracks: [for (final s in songs) Track('/m/$title/$s.flac', s, 60)]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <MethodCall>[];
  List<String>? folders;               // what the plugin says the music folders are
  // The engine's reports. The plugin listens to its channel once (asBroadcastStream) and stays listening, so every
  // test here shares the one stream.
  final states = StreamController<Object?>.broadcast();
  setUpAll(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('flacmn_audio/state'),
      MockStreamHandler.inline(onListen: (_, sink) => states.stream.listen(sink.success))));
  setUp(() {
    calls.clear();
    folders = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flacmn_audio'), (call) async {
      calls.add(call);
      return call.method == 'folders' ? folders : null;
    });
  });

  MethodCall last() => calls.lastWhere((m) => m.method != 'setArtwork');   // the lock screen's cover follows a play
  List<String> sent() => [for (final i in (last().arguments as Map)['items'] as List) (i as Map)['path'] as String];
  String name(String path) => p.basenameWithoutExtension(path);

  test('Play Next goes after the current song, Add to Queue at the end, and the engine is told in place', () async {
    final c = Collection()..library = Library('', [album('X', ['x1', 'x2', 'x3']), album('Y', ['y1', 'y2'])]);
    await c.playAlbum(0);
    expect(calls.map((m) => m.method), contains('setQueue'));
    await c.playNext(['/m/Y/y1.flac']);
    expect(c.queue.map(name), ['x1', 'y1', 'x2', 'x3']);
    expect(last().method, 'updateQueue');
    expect((last().arguments as Map)['index'], 0);
    await c.addToQueue(['/m/Y/y2.flac', '/gone.flac']);              // a path not in the library is left out
    expect(sent().map(name), ['x1', 'y1', 'x2', 'x3', 'y2']);
    expect(c.upNext.map(name), ['y1', 'x2', 'x3', 'y2']);
    await c.moveUpNext(3, 0);                                         // y2 to the front of Up Next
    expect(c.upNext.map(name), ['y2', 'y1', 'x2', 'x3']);
    final gone = await c.removeUpNext(1);
    expect(c.upNext.map(name), ['y2', 'x2', 'x3']);
    await c.insertUpNext(gone);                                    // Undo puts it back where it was
    expect(c.upNext.map(name), ['y2', 'y1', 'x2', 'x3']);
    await c.removeUpNext(1);
    final cleared = await c.clearUpNext();
    expect(c.queue.map(name), ['x1']);
    await c.addToQueue(cleared);                                      // Undo after Clear
    expect(c.upNext.map(name), ['y2', 'x2', 'x3']);
    expect(c.hasNext, isTrue);
    await c.clearUpNext();
    expect(c.hasNext, isFalse);                                       // Next is greyed out on the last song
  });

  test('Undo on Up Next puts the song back where it was even after the song playing changed', () async {
    final tmp = Directory.systemTemp.createTempSync('q');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final c = Collection(support: tmp.path);
    await c.start();
    c.library = Library('', [album('X', ['x1', 'x2', 'x3', 'x4'])]);
    addTearDown(c.dispose);
    await c.playAlbum(0);
    final gone = await c.removeUpNext(1);                             // x3
    expect(c.queue.map(name), ['x1', 'x2', 'x4']);
    states.add({'playing': true, 'index': 1, 'position': 0.0, 'duration': 60.0});   // on to x2 before Undo
    await Future<void>.delayed(Duration.zero);
    expect(c.engine.index, 1);
    await c.insertUpNext(gone);
    expect(c.queue.map(name), ['x1', 'x2', 'x3', 'x4']);
    expect(c.upNext.map(name), ['x3', 'x4']);
  });

  test('a report where only the place moved tells progress, not every list', () async {
    final tmp = Directory.systemTemp.createTempSync('q');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final c = Collection(support: tmp.path);
    await c.start();
    c.library = Library('', [album('X', ['x1', 'x2'])]);
    addTearDown(c.dispose);
    await c.playAlbum(0);
    states.add({'playing': true, 'index': 0, 'position': 1.0, 'duration': 60.0});
    await Future<void>.delayed(Duration.zero);
    var all = 0, progress = 0;
    c.addListener(() => all++);
    c.progress.addListener(() => progress++);
    for (final at in [1.25, 1.5, 1.75]) {
      states.add({'playing': true, 'index': 0, 'position': at, 'duration': 60.0});
      await Future<void>.delayed(Duration.zero);
    }
    expect((all, progress), (0, 3));
    expect(c.engine.position, 1.75);
    states.add({'playing': false, 'index': 0, 'position': 1.75, 'duration': 60.0});   // paused: a real change
    await Future<void>.delayed(Duration.zero);
    expect((all, progress), (1, 4));
  });

  test('a removed song and a deleted playlist come back with Undo', () {
    final c = Collection()..library = Library('', [album('X', ['x1', 'x2'])]);
    final a = c.newPlaylist('A'), b = c.newPlaylist('B');
    c.addToPlaylist(a, ['/m/X/x1.flac', '/m/X/x2.flac']);
    final gone = c.removeFromPlaylist(a, 0);
    expect(a.tracks.map(name), ['x2']);
    c.insertIntoPlaylist(a, 0, gone);
    expect(a.tracks.map(name), ['x1', 'x2']);
    final at = c.deletePlaylist(a);
    expect(c.playlists, [c.liked, b]);
    c.restorePlaylist(a, at);
    expect(c.playlists, [c.liked, a, b]);                                      // in its old place
  });

  test('an error from playback can be tapped away', () {
    final c = Collection()..error = 'Couldn\'t play 1.flac';
    c.dismissError();
    expect(c.error, isNull);
  });

  test('a playlist plays from the chosen song, skipping songs no longer in the library', () async {
    final c = Collection()..library = Library('', [album('X', ['x1', 'x2', 'x3'])]);
    final pl = c.newPlaylist('  ')..tracks.addAll(['/m/X/x3.flac', '/gone.flac', '/m/X/x1.flac']);
    expect(pl.name, 'Playlist 1');
    await c.play(pl.tracks, 2);
    expect(c.queue.map(name), ['x3', 'x1']);
    expect((last().arguments as Map)['index'], 1);
    c.movePlaylistTrack(pl, 2, 0);
    expect(pl.tracks.map(name), ['x1', 'x3', 'gone']);
  });

  test('playlists keep Documents songs when the app folder moves', () {
    final tmp = Directory.systemTemp.createTempSync('pl');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final file = p.join(tmp.path, 'playlists.json');
    savePlaylists(file, [Playlist('Mix', ['/old/Documents/A/1.flac', '/Picked/B/2.flac'])], docs: '/old/Documents');
    final [liked, mix] = loadPlaylists(file, docs: '/new/Documents');
    expect(liked.name, 'Liked songs');                                // always there, first
    expect(mix.name, 'Mix');
    expect(mix.tracks, ['/new/Documents/A/1.flac', '/Picked/B/2.flac']);
    expect(loadPlaylists(p.join(tmp.path, 'none.json'), docs: '/d').map((pl) => pl.id), ['liked']);
  });

  test('the heart: liked songs newest first, Liked songs never renamed or deleted', () {
    final c = Collection()..library = Library('', [album('X', ['x1', 'x2'])]);
    expect(c.playlists.map((pl) => pl.name), ['Liked songs']);
    c.setLiked('/m/X/x1.flac', true);
    c.toggleLiked('/m/X/x2.flac');
    c.setLiked('/m/X/x1.flac', true);                                 // liked already: stays where it is
    expect(c.liked.tracks.map(name), ['x2', 'x1']);
    expect(c.isLiked('/m/X/x2.flac'), isTrue);
    c.toggleLiked('/m/X/x2.flac');
    expect(c.liked.tracks.map(name), ['x1']);
    expect(c.isLiked('/m/X/x2.flac'), isFalse);
    final mix = c.newPlaylist('');
    expect((mix.name, c.playlists.first), ('Playlist 1', c.liked));
    c.renamePlaylist(c.liked, 'Hearts');
    c.deletePlaylist(c.liked);
    expect((c.liked.name, c.playlists.length), ('Liked songs', 2));
    expect(c.deletedPlaylists, isEmpty);
  });

  test('the queue comes back after a restart, paused at the same song and place', () async {
    final tmp = Directory.systemTemp.createTempSync('q');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final docs = p.join(tmp.path, 'Documents'), support = p.join(tmp.path, 'Support');
    final songs = [for (var n = 1; n <= 3; n++) p.join(docs, 'A', 'X', '0$n.flac')];
    for (final (i, s) in songs.indexed) {
      write(s, flacBytes(tags: {'ALBUM': 'X', 'ARTIST': 'A', 'TITLE': 'x${i + 1}', 'TRACKNUMBER': '${i + 1}'}));
    }
    folders = [docs];

    final first = Collection(support: support);
    await first.rescan();
    expect(first.queue, isEmpty);                                     // nothing saved yet: nothing to bring back
    await first.play(songs, 1);
    first.engine = const EngineState(playing: true, index: 1, position: 42.5);
    await first.playNext([songs[2]]);                                 // any change of the queue keeps it
    expect(first.queue.map(name), ['01', '02', '03', '03']);

    calls.clear();
    final again = Collection(support: support);
    await again.rescan();
    expect(again.queue, first.queue);
    expect((again.engine.index, again.engine.position), (1, 42.5));
    final set = calls.lastWhere((m) => m.method == 'setQueue').arguments as Map;
    expect((set['index'], set['position'], set['play']), (1, 42.5, false));   // ready to carry on, not playing

    File(songs[1]).deleteSync();                                      // the song that was playing has gone
    final later = Collection(support: support);
    await later.rescan();
    expect(later.queue.map(name), ['01', '03', '03']);
    expect((later.engine.index, later.engine.position), (1, 0.0));   // the next song, from its start
  });

  test('a song just given to the engine shows pause at once, then the engine\'s own word', () async {
    final tmp = Directory.systemTemp.createTempSync('start');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final c = Collection(support: tmp.path);
    await c.start();
    c.library = Library('', [album('X', ['x1', 'x2'])]);
    await c.playAlbum(0);
    expect((c.playing, c.engine.playing, c.waiting), (true, false, false));   // pause, before the engine has said
    states.add({'playing': false, 'index': 0, 'position': 0.0, 'duration': 60.0});
    await pumpEventQueue();
    expect(c.playing, isFalse);                                       // the engine's word wins: it didn't start
    c.dispose();
  });

  test('a playlists file that can\'t be read is put aside, not written over', () {
    final tmp = Directory.systemTemp.createTempSync('pl');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final file = p.join(tmp.path, 'playlists.json');
    File(file).writeAsStringSync('{"playlists": [{"name": 3}]}');
    expect(loadPlaylists(file, docs: '/d').map((pl) => pl.id), ['liked']);   // only Liked songs, empty
    expect(File(file).existsSync(), isFalse);
    expect(tmp.listSync().map((e) => p.basename(e.path)), [startsWith('playlists.json.unreadable-')]);
  });

  test('albums rank by songs played, a song counting after 30 s; the history is kept', () async {
    final tmp = Directory.systemTemp.createTempSync('hist');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final docs = p.join(tmp.path, 'Documents'), support = p.join(tmp.path, 'Support');
    final songs = [for (final s in ['X/01', 'X/02', 'Y/01']) p.join(docs, 'A', '$s.flac')];
    for (final (i, s) in songs.indexed) {
      write(s, flacBytes(seconds: 200, tags: {'ALBUM': i < 2 ? 'X' : 'Y', 'TITLE': 's$i', 'TRACKNUMBER': '${i + 1}'}));
    }
    folders = [docs];
    Future<void> engine(int index, double position) async {
      states.add({'playing': true, 'index': index, 'position': position, 'duration': 200.0});
      await pumpEventQueue();
    }

    List<(String, int)> ranked(Collection c) => [for (final r in c.albumsByListening()) (r.album.title, r.plays)];
    final c = Collection(support: support);
    await c.start();
    await c.play(songs);
    await engine(0, 10);
    expect(ranked(c), isEmpty);                                     // 10 s in: not yet
    await engine(0, 31);
    await engine(0, 40);                                            // still the same play
    await engine(1, 31);
    await engine(2, 31);
    expect(ranked(c), [('X', 2), ('Y', 1)]);
    await engine(2, 0);                                             // Y played again from its start
    await engine(2, 35);
    expect(ranked(c), [('Y', 2), ('X', 2)]);                        // a tie goes to the album played last
    c.dispose();

    final again = Collection(support: support);
    await again.rescan();
    expect(ranked(again), [('Y', 2), ('X', 2)]);
    expect(again.history, hasLength(4));
  });

  test('a song shorter than 4 s counts once a play, not at every report past half way', () async {
    final tmp = Directory.systemTemp.createTempSync('short');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final c = Collection(support: tmp.path);
    await c.start();
    c.library = Library('', [album('X', ['x1'])]);
    await c.play(['/m/X/x1.flac']);
    for (final at in [0.5, 1.6, 1.8, 1.95, 2.5]) {                 // a 3 s interlude
      states.add({'playing': true, 'index': 0, 'position': at, 'duration': 3.0});
      await pumpEventQueue();
    }
    expect(c.history, hasLength(1));
    for (final at in [0.2, 1.7]) {                                  // played again from its start
      states.add({'playing': true, 'index': 0, 'position': at, 'duration': 3.0});
      await pumpEventQueue();
    }
    expect(c.history, hasLength(2));
    c.dispose();
  });

  test('Storage: a received album taken off the phone is deleted, and the computers are told', () async {
    final tmp = Directory.systemTemp.createTempSync('storage');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final docs = p.join(tmp.path, 'Documents'), support = p.join(tmp.path, 'Support');
    final album = p.join(docs, 'From flacmn', 'Nina Simone', 'Pastel Blues');
    write(p.join(album, '01.flac'), flacBytes(tags: {'ALBUM': 'Pastel Blues', 'ARTIST': 'Nina Simone', 'TITLE': 'One'}));
    write(p.join(docs, 'Mine', 'Own', '01.flac'), flacBytes(tags: {'ALBUM': 'Own', 'ARTIST': 'Me', 'TITLE': 'Two'}));
    folders = [docs];
    final c = Collection(support: support);
    await c.rescan();
    expect(c.library.albums.length, 2);
    await c.receiver.removeFromPhone(p.join(docs, 'Mine', 'Own'));     // not one received: left alone
    expect(Directory(p.join(docs, 'Mine', 'Own')).existsSync(), isTrue);
    await c.receiver.removeFromPhone(album);
    expect(Directory(p.join(docs, 'From flacmn', 'Nina Simone')).existsSync(), isFalse);
    expect([for (final a in c.library.albums) a.title], ['Own']);
    final marks = jsonDecode(File(p.join(support, 'synced.json')).readAsStringSync()) as Map;
    expect([for (final e in marks['_removed'] as List) (e as Map)['dir']], ['Nina Simone/Pastel Blues']);
  });

  test('how Albums lists them and Artists are sorted is kept; an unknown word is read past', () async {
    final tmp = Directory.systemTemp.createTempSync('q');
    addTearDown(() => tmp.deleteSync(recursive: true));
    folders = [];
    final c = Collection(support: tmp.path);
    addTearDown(c.dispose);
    await c.refresh();
    expect((c.albumsBy, c.artistsBy), ('title', 'name'));          // A to Z the first time
    c.browse(view: 'genre', sort: 'albums');
    c.browse(view: 'shelves', sort: 'plays');                     // not a way: no change
    expect((c.albumsBy, c.artistsBy), ('genre', 'albums'));
    final again = Collection(support: tmp.path);
    addTearDown(again.dispose);
    await again.refresh();
    expect((again.albumsBy, again.artistsBy), ('genre', 'albums'));
    File(p.join(tmp.path, 'browse.txt')).writeAsStringSync('albums=shelves\nartists=year\n');
    final odd = Collection(support: tmp.path);
    addTearDown(odd.dispose);
    await odd.refresh();
    expect((odd.albumsBy, odd.artistsBy), ('title', 'name'));
  });
}
