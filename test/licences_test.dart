// What the app ships must carry no GPL code, so flacmn stays under the Apache License 2.0 and in the app stores
// (owner, 2026-11-16; spcmn's own licence from 2026-11-03). Reads each package's own licence file, found through .dart_tool/package_config.json.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The Flutter SDK's own packages: the engine's licence file lists many projects' terms (FreeType's choice of
/// licences among them), and Flutter adds them to Settings › Licences itself.
const sdkPackages = {
  'flutter', 'flutter_test', 'flutter_driver', 'integration_test', 'sky_engine', 'fuchsia_remote_debug_protocol',
  'flutter_web_plugins', 'flutter_localizations',
};

bool strongCopyleft(String text) {
  final plain = text.replaceAll(RegExp(r'(LESSER|LIBRARY)\s+GENERAL\s+PUBLIC', caseSensitive: false), '');
  return RegExp(r'GNU\s+(AFFERO\s+)?GENERAL\s+PUBLIC\s+LICEN[CS]E', caseSensitive: false).hasMatch(plain);
}

void main() {
  test('tells the GPL from the LGPL', () {
    expect(strongCopyleft('GNU GENERAL PUBLIC LICENSE Version 3'), isTrue);
    expect(strongCopyleft('GNU AFFERO GENERAL PUBLIC LICENSE'), isTrue);
    expect(strongCopyleft('GNU LESSER GENERAL PUBLIC LICENSE'), isFalse);
    expect(strongCopyleft('Permission is hereby granted, free of charge'), isFalse);
  });

  test('no package the app uses is under the GPL', () {
    final config = File('.dart_tool/package_config.json');
    expect(config.existsSync(), isTrue, reason: 'run flutter pub get first');
    final base = config.absolute.parent.uri;
    final packages = (jsonDecode(config.readAsStringSync())['packages'] as List).cast<Map<String, dynamic>>();
    final licence = RegExp(r'^(LICEN[CS]E|COPYING)(\..*)?$', caseSensitive: false);
    final gpl = <String>[];
    for (final p in packages) {
      final name = p['name'] as String;
      if (sdkPackages.contains(name)) continue;
      final root = Directory.fromUri(base.resolve(p['rootUri'] as String));
      if (!root.existsSync()) continue;
      for (final f in root.listSync().whereType<File>()) {
        if (!licence.hasMatch(f.uri.pathSegments.last)) continue;
        if (strongCopyleft(utf8.decode(f.readAsBytesSync(), allowMalformed: true))) gpl.add(name);
      }
    }
    expect(gpl, isEmpty, reason: 'a GPL package would make the app GPL');
  });
}
