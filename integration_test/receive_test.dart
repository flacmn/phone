// ignore_for_file: avoid_print
// Receiving from the real desktop flacmn, end to end: finds the computer over Bonjour, pairs with its code, copies
// every album on offer into From flacmn, and checks the library reads each format with the right quality.
//   flutter test integration_test/receive_test.dart -d <simulator> --dart-define=FLACMN_CODE=<the 6-digit code>
//     [--dart-define=FLACMN_PORT=<its port>]
// with desktop flacmn's Send to phone open (or tools/desktop_link.py, which offers one album in every format).
// Leave FLACMN_CODE out to skip it.

import 'dart:io';

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/app/receiver.dart';
import 'package:flacmn/main.dart';
import 'package:flacmn/sync/receive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;

const code = String.fromEnvironment('FLACMN_CODE');
const port = int.fromEnvironment('FLACMN_PORT'); // which computer, when more than one flacmn is advertising

Future<void> waitFor(
  WidgetTester tester,
  bool Function() ok,
  String what, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final end = DateTime.now().add(timeout);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting for $what');
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('receives every format from desktop flacmn', skip: code.isEmpty, (tester) async {
    final c = Collection();
    await tester.pumpWidget(FlacmnApp(c: c));
    await c.start();
    await tester.pumpAndSettle();
    final r = Receiver(c)..look();
    addTearDown(r.dispose);
    final from = Directory(r.into);
    if (from.existsSync()) from.deleteSync(recursive: true); // a clean copy each run

    bool wanted(Computer k) => port == 0 || k.port == port;
    await waitFor(tester, () => r.computers.any(wanted), 'Bonjour to find the computer');
    final k = r.computers.firstWhere(wanted);
    print('FLACMN: found ${k.name} at ${k.host}:${k.port}');
    await r.connect(k, code: code);
    expect(r.albums, isNotEmpty);
    print('FLACMN: ${r.albums.length} albums offered, ${r.remaining} bytes');
    await r.receiveAll();
    expect(r.error, isNull);
    expect(r.remaining, 0);

    for (final a in r.albums) {
      for (final f in a.files) {
        expect(File(p.join(r.into, a.dir, f.path)).lengthSync(), f.size, reason: '${a.dir}/${f.path}');
      }
    }
    expect(
      from.listSync(recursive: true).where((e) => p.basename(e.path).startsWith('.')),
      isEmpty,
      reason: 'no .part files left behind',
    );

    final got = {
      for (final a in c.library.albums)
        if (p.isWithin(r.into, a.dir)) p.basename(a.dir): (a.quality, a.fmt, a.tracks.length),
    };
    for (final e in got.entries) {
      print('FLACMN: ${e.key}: ${e.value}');
    }
    expect(got, hasLength(r.albums.length));
    expect(got['Studio Master (FLAC 16-44.1)']?.$1, 'lossless');
    expect(got['Studio Master (ALAC 16-44.1)']?.$1, 'lossless');
    expect(got['Studio Master (AAC 256)']?.$1, 'lossy');
    expect(got['Studio Master (AAC 128)']?.$1, 'lossy');
    expect(got['Studio Master (MP3 320)']?.$1, 'lossy');
    expect(got['Studio Master (MP3 320)']?.$3, 2);

    final before = r.have.values.fold(0, (s, n) => s + n);
    await r.receiveAll(); // again: everything is there, nothing is copied
    expect(r.have.values.fold(0, (s, n) => s + n), before);

    final aac = c.library.albums.indexWhere((a) => a.dir.endsWith('(AAC 256)'));
    await c.playAlbum(aac);
    await waitFor(tester, () => c.engine.playing && c.engine.position > 0.5, 'the received AAC album to play');
    expect(c.engine.error, isNull);
    await c.audio.pause();
  });
}
