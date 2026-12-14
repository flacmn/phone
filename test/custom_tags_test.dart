// Albums sent from the computer arrive by themselves, a computer out of reach isn't said every time the app is opened,
// and custom tags reach the phone as Albums' filters
// (docs/receive-from-desktop.md, "Custom tags").
import 'dart:convert';
import 'dart:io';

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/library/custom_tags.dart';
import 'package:flacmn/library/labels.dart';
import 'package:flacmn/sync/receive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'library_test.dart' show flacBytes, write;
import 'receive_test.dart' show Desk, desktop;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // real connections, to the stand-in desktop
  late Directory tmp;
  late String docs, support;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('custom');
    docs = p.join(tmp.path, 'Documents');
    support = p.join(tmp.path, 'Support');
    write(p.join(docs, 'Mine', 'Own', '01.flac'), flacBytes(tags: {'ALBUM': 'Own', 'ARTIST': 'Me', 'TITLE': 'One'}));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flacmn_audio'),
      (call) async => call.method == 'folders'
          ? [docs]
          : call.method == 'deviceName'
          ? 'iPhone'
          : null,
    );
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<(Collection, Desk, HttpServer)> connected({Desk? desk}) async {
    final d = desk ?? Desk();
    final server = await desktop({
      '01.flac': [1, 2, 3, 4],
    }, desk: d);
    addTearDown(() => server.close(force: true));
    Pairings(p.join(support, 'pairings.json')).save('mac', 'tok');
    final c = Collection(support: support);
    await c.rescan();
    await c.receiver.connect(Computer(id: 'mac', name: 'flacmn on Studio Mac', host: '127.0.0.1', port: server.port));
    return (c, d, server);
  }

  String received(String dir) => p.join(docs, 'From flacmn', dir);

  test('what the computer sends arrives by itself, and again when it sends more', () async {
    final (c, desk, _) = await connected();
    final r = c.receiver;
    expect(r.remaining, greaterThan(0));
    await r.autoReceive();
    expect(File(p.join(received('Nina Simone/Pastel Blues'), '01.flac')).readAsBytesSync(), [1, 2, 3, 4]);
    expect(r.remaining, 0);
    desk.albums = [
      {
        'id': 'w1',
        'artist': 'Nina Simone',
        'title': 'Baltimore',
        'dir': 'Nina Simone/Baltimore',
        'files': [
          {'path': '01.flac', 'size': 3},
        ],
      },
    ];
    await r.autoReceive();
    expect(File(p.join(received('Nina Simone/Baltimore'), '01.flac')).readAsBytesSync(), [1, 2, 3]);
    expect(r.error, isNull);
  });

  test('a computer that has gone isn\'t said when it\'s asked in the background', () async {
    final (c, _, server) = await connected();
    await server.close(force: true);
    await c.receiver.refresh(quiet: true);
    expect(c.receiver.error, isNull);
    await c.receiver.autoReceive();
    expect(c.receiver.error, isNull);
    await c.receiver.refresh(); // asked for on the Receive screen: said there
    expect(c.receiver.error, contains('Couldn\'t reach'));
  });

  test('custom tags: the categories kept, each album\'s choice beside it, listed once switched on', () async {
    final desk = Desk()
      ..customTags = [
        {
          'name': 'BPM',
          'key': 'BPM',
          'options': ['Under 90', '90-120', 'Over 120'],
        },
        {
          'name': 'Mood',
          'key': 'MOOD',
          'options': ['Calm', 'Bright'],
        },
      ]
      ..custom = {'BPM': '90-120'};
    final (c, _, _) = await connected(desk: desk);
    expect([for (final t in c.customTags) t.name], ['BPM', 'Mood']);
    expect(c.customTags.first.options, ['Under 90', '90-120', 'Over 120']);
    await c.receiver.autoReceive();
    final dir = received('Nina Simone/Pastel Blues');
    expect(AlbumLabels.read(dir)!.custom, {'BPM': '90-120'});

    // changed in Edit tags on the computer: the phone's copy follows without the album being sent again
    desk.custom = {'BPM': 'Over 120', 'MOOD': 'Calm'};
    await c.receiver.autoReceive();
    expect(AlbumLabels.read(dir)!.custom, {'BPM': 'Over 120', 'MOOD': 'Calm'});

    // off until switched on; kept across launches
    expect(c.customTagsOn, isFalse);
    expect(c.albumsViewOk('tag:BPM'), isFalse);
    c.setCustomTagsOn(true);
    expect(c.albumViewsNow, containsAll(['tag:BPM', 'tag:MOOD']));
    c.browse(view: 'tag:MOOD');
    expect(c.albumsViewNow, 'tag:MOOD');
    final kept = CustomTagsFile(p.join(support, 'custom-tags.json')).read();
    expect(kept.on, isTrue);
    expect([for (final t in kept.tags) t.key], ['BPM', 'MOOD']);
    c.setCustomTagsOn(false);
    expect(c.albumsViewNow, 'title');

    // all taken out on the computer: gone here too
    desk.customTags = [];
    await c.receiver.autoReceive();
    expect(c.customTags, isEmpty);
  });

  test('an album\'s choices are read and written with its other labels', () {
    final l = AlbumLabel.fromOffer({
      'custom': {'bpm': ' Fast ', 'MOOD': ''},
    })!;
    expect(l.custom, {'BPM': 'Fast'});
    expect(AlbumLabel.fromOffer(jsonDecode(jsonEncode(l.toOffer())) as Map)!.custom, {'BPM': 'Fast'});
    expect(AlbumLabel.fromOffer({'custom': <String, String>{}}), isNull);
    expect(
      CustomTag.list([
        {
          'name': 'Mood',
          'options': ['Calm', ''],
        },
        {'name': ''},
        'x',
      ]).single.key,
      'MOOD',
    );
  });
}
