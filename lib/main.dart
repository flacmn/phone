/// flacmn on the phone: a music player for your own files.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app/collection.dart';
import 'app/screens.dart';
import 'app/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // edge to edge on Android, as on the iPhone: the pages and the playing bar run under see-through system bars (each
  // screen sets their icons light or dark for what's under them)
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarContrastEnforced: false,
    ),
  );
  final c = Collection();
  // the last wash's colour, so the screens open in it
  await c.loadWash();
  // the bundled faces' licences, in Settings › Licences
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'TeX Gyre Heros',
    ], await rootBundle.loadString('assets/fonts/GUST-FONT-LICENSE.txt'));
    yield LicenseEntryWithLineBreaks(['IBM Plex Mono'], await rootBundle.loadString('assets/fonts/IBM-PLEX-OFL.txt'));
  });
  c.start();
  runApp(FlacmnApp(c: c));
}

class FlacmnApp extends StatelessWidget {
  const FlacmnApp({super.key, required this.c});
  final Collection c;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'flacmn',
    debugShowCheckedModeBanner: false,
    theme: theme(),
    home: Home(c: c),
  );
}
