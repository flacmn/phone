part of '../screens.dart';

/// One part flacmn is made with, as Settings › Licences lists it: its name, its licence's name, a short notice (its
/// first copyright line) and the full texts.
typedef Licensed = ({String name, String licence, String notice, List<String> texts});

/// The licences Flutter and the app registered ([LicenseRegistry]), one entry per part, sorted by name.
Future<List<Licensed>> readLicences() async {
  final texts = <String, List<String>>{};
  await for (final e in LicenseRegistry.licenses) {
    final text = e.paragraphs.map((p) => '${'    ' * math.max(0, p.indent)}${p.text}').join('\n\n');
    for (final name in e.packages) {
      final list = texts[name] ??= [];
      if (!list.contains(text)) list.add(text);
    }
  }
  return [
    for (final MapEntry(key: name, value: all) in texts.entries)
      (name: name, licence: _licenceNames(all), notice: _notice(all), texts: all),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// The licences' names, told from their words: "MIT", "BSD 3-Clause", "Apache 2.0", "SIL Open Font Licence 1.1" ….
String _licenceNames(List<String> texts) {
  String name(String t) {
    bool has(String s) => t.toLowerCase().contains(s.toLowerCase());
    if (has('SIL OPEN FONT LICENSE')) return 'SIL Open Font Licence 1.1';
    if (has('GUST Font License') || has('LaTeX Project Public License')) return 'GUST Font Licence';
    if (has('Apache License')) return 'Apache 2.0';
    if (has('Mozilla Public License')) return 'Mozilla Public Licence 2.0';
    if (has('Boost Software License')) return 'Boost';
    if (has('FreeType Project')) return 'FreeType';
    if (has('UNICODE') && has('Unicode, Inc')) return 'Unicode';
    if (has('Permission is hereby granted, free of charge')) return 'MIT';
    if (has('Redistribution and use in source and binary forms')) {
      return has('Neither the name') || has('names of its contributors') ? 'BSD 3-Clause' : 'BSD 2-Clause';
    }
    if (has('Permission to use, copy, modify, and/or distribute') ||
        has('Permission to use, copy, modify, and distribute')) {
      return 'ISC';
    }
    if (has("provided 'as-is'")) return 'zlib';
    if (has('public domain')) return 'Public domain';
    return 'Its own terms';
  }

  final names = <String>{for (final t in texts) name(t)}.toList();
  return names.length <= 3 ? names.join(', ') : '${names.take(3).join(', ')} and others';
}

/// The first copyright line among [texts], shortened, or "".
String _notice(List<String> texts) {
  final line = RegExp(r'^\s*(Copyright|\(c\)|©).*$', caseSensitive: false, multiLine: true);
  for (final t in texts) {
    final m = line.firstMatch(t);
    if (m == null) continue;
    final s = m[0]!.trim().replaceAll(RegExp(r'\s+'), ' ');
    return s.length > 90 ? '${s.substring(0, 89)}…' : s;
  }
  return '';
}

/// Settings › Licences, in place of Flutter's own page: on Home's
/// wash as Settings is, the fonts first, then the code, each part a row with its licence's name and its copyright
/// line; its full text a tap away.
class LicencesScreen extends StatelessWidget {
  const LicencesScreen({super.key, required this.c, this.licences});
  final Collection c;
  final Future<List<Licensed>>? licences; // a test's own; else what's registered

  static const fonts = {'TeX Gyre Heros', 'IBM Plex Mono'};

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) => _Page(
      c: c,
      title: 'Licences',
      wash: _washColour(c),
      clear: true,
      body: FutureBuilder<List<Licensed>>(
        future: licences ?? _all,
        builder: (context, snap) {
          final all = snap.data;
          if (all == null) {
            return Center(
              child: snap.hasError
                  ? const _Empty(text: 'The licences couldn\'t be read')
                  : MnDots(width: 42, colour: _inkIn(context), label: 'Reading the licences'),
            );
          }
          Widget row(Licensed l) => _Row(
            title: l.name,
            strong: true,
            lines: 2,
            detail: [l.licence, if (l.notice.isNotEmpty) l.notice].join(' · '),
            trailing: SpcIcon(Glyph.chevron, color: _detailIn(context)),
            onTap: () => _open(context, _LicenceText(c: c, part: l)),
          );
          final own = [
            for (final l in all)
              if (fonts.contains(l.name)) l,
          ];
          final code = [
            for (final l in all)
              if (!fonts.contains(l.name)) l,
          ];
          return ListView(
            padding: EdgeInsets.only(bottom: 16 + MediaQuery.paddingOf(context).bottom),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  'flacmn™ $appVersion is made with these. Tap one for its licence in full.',
                  style: TextStyle(fontSize: 13, color: _inkIn(context)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(_legalese, style: TextStyle(fontSize: 13, color: _inkIn(context))),
              ),
              if (own.isNotEmpty) ...[const _Heading('Fonts'), for (final l in own) row(l)],
              if (code.isNotEmpty) ...[const _Heading('Code'), for (final l in code) row(l)],
            ],
          );
        },
      ),
    ),
  );

  static final Future<List<Licensed>> _all = readLicences();
}

/// One part's licence in full, in the wash's ink.
class _LicenceText extends StatelessWidget {
  const _LicenceText({required this.c, required this.part});
  final Collection c;
  final Licensed part;

  @override
  Widget build(BuildContext context) => _Page(
    c: c,
    title: part.name,
    subtitle: part.licence,
    wash: _washColour(c),
    clear: true,
    body: Builder(
      builder: (context) => ListView(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          for (final (i, t) in part.texts.indexed) ...[
            if (i > 0) Divider(height: 32, color: _inkIn(context).withValues(alpha: 0.2)),
            Text(t, style: TextStyle(fontSize: 13, height: 1.4, color: _inkIn(context))),
          ],
        ],
      ),
    ),
  );
}
