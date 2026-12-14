/// What desktop flacmn or flacmn deck knows about an album that its files don't say (docs/receive-from-desktop.md,
/// "Labels"): where it came from (a CD it ripped and checked, a record or tape it recorded) and what its quality check
/// found (genuine hi-res, upsampled, from a lossy file), shown in the quality row in place of Lossless or Hi-res; and
/// the colour chosen for it on the computer, which its band and page are washed in over its cover's.
///
/// A received album keeps them in a hidden `.flacmn.json` in its own folder (From flacmn is the app's), so they go
/// when the album goes; a streamed album has them from the player's list.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

const labelsFile = '.flacmn.json';

class AlbumLabel {
  const AlbumLabel({this.source = '', this.label = '', this.how = '', this.date = '', this.verdict = '',
      this.hires = false, this.detail = '', this.colour = '', this.cutoffHz = 0, this.custom = const {}});
  final String source;    // "cd", "vinyl", "tape", "minidisc", or "" when not known
  final String label;     // "CD", "Vinyl"...
  final String how;       // "ripped by flacmn", "EAC log, checksums match", "recorded with flacmn"
  final String date;      // when, "2026-10-30"
  final String verdict;   // "lossless", "lossy_source", "upsampled", "padded", or "" when not checked
  final bool hires;       // with "lossless": hi-res that's been checked, not just a sample rate
  final String detail;    // the check's own words
  final String colour;    // "#rrggbb" chosen on the computer (owner, 2026-11-02), or "" for the cover's
  final int cutoffHz;     // with "upsampled": where the sound stops as the check measured it, 0 when not sent
  /// The album's custom tags as chosen on the computer ({"BPM": "90-120"}, by the tag's name in capitals; owner,
  /// 2026-12-09: categories made in desktop's Settings › Custom tags; custom_tags.dart).
  final Map<String, String> custom;

  bool get isEmpty => label.isEmpty && verdict.isEmpty && colour.isEmpty && custom.isEmpty;

  /// From an album as /phone/albums lists it ("origin", "verdict" and "colour"); null when it has none of them.
  static AlbumLabel? fromOffer(Map<Object?, Object?> a) {
    final o = a['origin'] is Map ? a['origin'] as Map : const {}, v = a['verdict'] is Map ? a['verdict'] as Map : const {};
    final c = '${a['colour'] ?? ''}'.toLowerCase();
    final l = AlbumLabel(source: '${o['source'] ?? ''}', label: '${o['label'] ?? ''}', how: '${o['how'] ?? ''}',
        date: '${o['date'] ?? ''}', verdict: '${v['verdict'] ?? ''}', hires: v['hires'] == true,
        detail: '${v['detail'] ?? ''}', colour: RegExp(r'^#[0-9a-f]{6}$').hasMatch(c) ? c : '',
        cutoffHz: v['cutoff_hz'] is num ? (v['cutoff_hz'] as num).round() : 0,
        custom: {
          if (a['custom'] case final Map m)
            for (final e in m.entries)
              if ('${e.value}'.trim().isNotEmpty) '${e.key}'.toUpperCase(): '${e.value}'.trim(),
        });
    return l.isEmpty ? null : l;
  }

  /// As the offer has it, so the same reader reads it back.
  Map<String, Object?> toOffer() => {
        if (label.isNotEmpty) 'origin': {'source': source, 'label': label, 'how': how, 'date': date},
        if (verdict.isNotEmpty)
          'verdict': {'verdict': verdict, 'hires': hires, 'detail': detail, if (cutoffHz > 0) 'cutoff_hz': cutoffHz},
        if (colour.isNotEmpty) 'colour': colour,
        if (custom.isNotEmpty) 'custom': custom,
      };
}

/// What an album's quality shows, in the quality words of all three apps (owner, 2026-11-30: "Hi-res · Lossless ·
/// Compressed", a dot and one plain word): the dot's colour (`q`: "hires", "lossless" or "lossy"), the word, the
/// check's note, and the source label (CD, Vinyl...), which the album's page shows beside the word and the cards leave
/// out (it took the word's place from 2026-10-30 until then). The word follows the audio, as desktop's check found it:
/// hi-res found upsampled or padded is Lossless, a lossless file made from a lossy one is Compressed.
({String q, String word, String note, String source}) shownQuality(String quality, AlbumLabel? l) {
  if (quality == 'lossy') return (q: 'lossy', word: 'Compressed', note: '', source: '');
  if (l == null) {
    return (q: quality, word: quality == 'hires' ? 'Hi-res' : quality == 'lossless' ? 'Lossless' : '', note: '',
        source: '');
  }
  // the shared wording of all three apps (owner, 2026-12-01: terse, the fact and its number with units)
  final stops = l.cutoffHz > 0 ? ': sound stops at ${(l.cutoffHz / 1000).toStringAsFixed(1)} kHz' : '';
  if (l.verdict == 'lossy_source') return (q: 'lossy', word: 'Compressed', note: 'Made from an MP3$stops', source: '');
  // real hi-res, checked, says only "Hi-res": no "verified" after it (owner, 2026-11-30, after trying the build)
  // the words of desktop and the deck (final UX pass, 2026-11-30, F6): a CD upsampled to 24/96 measures about 25.6 kHz,
  // a 48 kHz source about 28, so under 26.8 kHz (or not sent) it was a CD
  final note = switch (l.verdict) {
    'upsampled' => l.cutoffHz == 0 || l.cutoffHz < 26800 ? 'Upscaled from a CD' : 'Upscaled from a lower resolution$stops',
    'padded' => 'Upscaled from 16-bit',
    _ => '',
  };
  // fake hi-res is CD quality inside: Lossless, its dot green
  final q = quality == 'hires' && (l.verdict == 'upsampled' || l.verdict == 'padded') ? 'lossless' : quality;
  return (q: q, word: q == 'hires' ? 'Hi-res' : q == 'lossless' ? 'Lossless' : '', note: note, source: l.label);
}

/// The labels of the albums in the library, by album folder (absolute, as `Album.dir`).
class AlbumLabels {
  final _streamed = <String, AlbumLabel>{};
  final _read = <String, AlbumLabel?>{};

  /// A streamed album's labels, from its player's list.
  void streamed(String albumDir, AlbumLabel? l) {
    if (l == null) {
      _streamed.remove(albumDir);
    } else {
      _streamed[albumDir] = l;
    }
  }

  /// Forget what was read from albums' folders (after a rescan: albums come and go).
  void reread() => _read.clear();

  AlbumLabel? of(String albumDir) => _streamed[albumDir] ?? _read.putIfAbsent(albumDir, () => read(albumDir));

  static AlbumLabel? read(String albumDir) {
    try {
      final j = jsonDecode(File(p.join(albumDir, labelsFile)).readAsStringSync());
      return j is Map ? AlbumLabel.fromOffer(j) : null;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Keep [l] beside a received album's files ([albumDir]), or take the file away when there's nothing to say.
  static void write(String albumDir, AlbumLabel? l) {
    final f = File(p.join(albumDir, labelsFile));
    try {
      if (l == null) {
        if (f.existsSync()) f.deleteSync();
      } else {
        final text = jsonEncode(l.toOffer());
        // asked again every so often while connected ([Receiver.refresh]): written only when it changed
        if (!f.existsSync() || f.readAsStringSync() != text) f.writeAsStringSync(text);
      }
    } on FileSystemException {
      // the album's folder isn't there (nothing arrived): nothing to label
    }
  }
}

/// The app's one set of labels.
final albumLabels = AlbumLabels();

/// An album's colour ("#rrggbb", or "" without one): the one chosen for it on the computer, else its cover's ([trace]).
String albumTrace(String albumDir, String trace) {
  final chosen = albumLabels.of(albumDir)?.colour ?? '';
  return chosen.isNotEmpty ? chosen : trace;
}
