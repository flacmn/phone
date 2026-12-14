// Choosing albums on the phone (docs/receive-from-desktop.md, "Choosing albums on the phone"): the paired computer's library read, albums asked for, then received, against the stand-in desktop.
import 'dart:io';

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/app/receiver.dart';
import 'package:flacmn/app/screens.dart';
import 'package:flacmn/app/theme.dart';
import 'package:flacmn/sync/receive.dart';
import 'package:flutter/material.dart';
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
    tmp = Directory.systemTemp.createTempSync('choose');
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
    Receiver.wantPoll = const Duration(milliseconds: 20);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<(Collection, Desk)> connected() async {
    final desk = Desk();
    final server = await desktop({
      '01.flac': [1, 2, 3, 4],
    }, desk: desk);
    addTearDown(() => server.close(force: true));
    Pairings(p.join(support, 'pairings.json')).save('mac', 'tok');
    final c = Collection(support: support);
    await c.rescan();
    await c.receiver.connect(Computer(id: 'mac', name: 'flacmn on Studio Mac', host: '127.0.0.1', port: server.port));
    return (c, desk);
  }

  test('the library is read, albums asked for are got ready, then received like any other', () async {
    final (c, desk) = await connected();
    final r = c.receiver;
    expect(r.canChoose, isTrue);
    await r.readLibrary();
    expect([for (final a in r.library!) a.title], ['Pastel Blues', 'Wild Is the Wind', 'Baltimore']);
    await r.want(['L1'], what: 'Wild Is the Wind');
    expect(desk.wanted, [
      ['L1'],
    ]);
    expect(r.getting, isNull);
    expect(r.error, isNull);
    expect(File(p.join(docs, 'From flacmn', 'Nina Simone', 'L1', '01.flac')).readAsBytesSync(), [1, 2, 3]);
    expect(r.library!.firstWhere((a) => a.id == 'L1').onPhone, isTrue);
    expect(desk.had!['plays'], isNotEmpty, reason: 'what it plays went with what it has');
  });

  test('an older computer: nothing to choose from, said plainly', () async {
    final server = await desktop({
      '01.flac': [1],
    }, library: false);
    addTearDown(() => server.close(force: true));
    Pairings(p.join(support, 'pairings.json')).save('mac', 'tok');
    final c = Collection(support: support);
    await c.rescan();
    await c.receiver.connect(Computer(id: 'mac', name: 'flacmn on Studio Mac', host: '127.0.0.1', port: server.port));
    await c.receiver.readLibrary();
    expect(c.receiver.libraryOlder, isTrue);
    expect(answeredWith('flacmn on Studio Mac', 404), 'Studio Mac needs updating for this');
  });

  testWidgets('Choose albums lists the computer\'s albums; one on the phone is ticked, a pick says its size', (
    tester,
  ) async {
    late Collection c;
    await tester.runAsync(() async {
      (c, _) = await connected();
      await c.receiver.readLibrary();
    });
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: ChooseAlbumsScreen(c: c),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Choose albums'), findsOneWidget);
    expect(find.text('Wild Is the Wind'), findsOneWidget);
    expect(find.textContaining('Nina Simone · 1966 · Lossless'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('On this')), findsOneWidget); // Pastel Blues: on its On my phone
    expect(find.textContaining('Get '), findsNothing);
    await tester.tap(find.text('Wild Is the Wind'));
    await tester.pump();
    expect(find.textContaining('Get 1 album · about'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'balt');
    await tester.pump();
    expect(find.text('Wild Is the Wind'), findsNothing);
    expect(find.text('Baltimore'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
