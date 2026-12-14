// ignore_for_file: avoid_print
// Copies an album through iOS's background downloader (lib/sync/background.dart, Copier.swift), on a simulator or
// phone, from a Deck or computer at FLACMN_COPY_FROM (host:port) with its pairing code FLACMN_COPY_CODE, the album
// FLACMN_COPY_ALBUM (its title). Meant to be watched from outside: press Home after "FLACMN: copying", see the
// parts grow in the app's folder while it's away, then open the app again:
//   flutter test integration_test/background_copy_test.dart -d <id> --dart-define=FLACMN_COPY_FROM=127.0.0.1:8781 \
//     --dart-define=FLACMN_COPY_CODE=123456 --dart-define=FLACMN_COPY_ALBUM="Big Copy"
// A slow link (lab: a proxy at 1 MB/s) gives time to leave the app mid-copy.

import 'dart:io';

import 'package:flacmn/sync/background.dart';
import 'package:flacmn/sync/receive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const from = String.fromEnvironment('FLACMN_COPY_FROM'),
    code = String.fromEnvironment('FLACMN_COPY_CODE'),
    title = String.fromEnvironment('FLACMN_COPY_ALBUM');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('an album copies through the background downloader', (tester) async {
    final [host, port] = from.split(':');
    final client = SyncClient(Computer(id: 'copy-test', name: 'Copy test', host: host, port: int.parse(port)));
    client.token = await client.pair(code, 'iPhone simulator');
    final album = (await client.albums()).firstWhere((a) => a.title == title);
    final into = p.join((await getApplicationDocumentsDirectory()).path, 'Copy test');
    SyncClient.background = BackgroundCopy(PluginCopyPort());
    print('FLACMN: into $into');
    print('FLACMN: copying ${album.files.length} files, ${album.size} bytes');
    final start = DateTime.now();
    var shown = 0;
    await client.download(
      album,
      into,
      progress: (done, total) {
        final tenth = done * 10 ~/ total;
        if (tenth > shown) {
          shown = tenth;
          print('FLACMN: ${tenth * 10} % at ${DateTime.now().difference(start).inSeconds} s');
        }
      },
    );
    print('FLACMN: done in ${DateTime.now().difference(start).inSeconds} s');
    expect(SyncClient.present(album, into), album.size);
    expect(Directory(into).listSync(recursive: true).where((e) => e.path.endsWith('.part')), isEmpty);
  }, timeout: const Timeout(Duration(minutes: 10)));
}
