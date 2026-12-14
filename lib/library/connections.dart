/// Connections on the phone (spcmn repo, plans/connections.md: "the phone stays simple; the desktop gets the depth"):
/// an album's nearest albums by the people who made them, and who links them. Desktop flacmn builds the listening
/// matrix (its Connections tab, `libmn/matrix.py`) and serves it as one gzipped file (`GET /phone/matrix`,
/// docs/receive-from-desktop.md); the phone keeps the last one (matrix.json.gz in Application Support) and reads it here.
///
/// Links come from credits only, never from plays. When the desktop has the credit embeddings, the file carries each
/// album's nearest albums by them ("near") and those come first; otherwise albums are near when they share people,
/// each person counting for less the more albums they're on.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'rules.dart';

const _weight = {'artist': 1.0, 'producer': 0.9, 'writer': 0.6, 'musician': 0.6, 'engineer': 0.45, 'label': 0.15};
const roleNames = {
  'artist': 'Artist',
  'producer': 'Producer',
  'writer': 'Writer',
  'musician': 'Musician',
  'engineer': 'Engineer',
  'label': 'Label',
};
const _hubMax = 80; // someone on more albums than this (a big label) links nothing on their own

/// One album near another, and the people between them (strongest first).
class Connection {
  const Connection(this.album, this.title, this.artist, this.own, this.via, this.score);
  final int album; // its place in the matrix
  final String title, artist;
  final bool own; // in the desktop's library (else one of a few the people on yours also made)
  final List<({String name, String role})> via;
  final double score;
}

class Matrix {
  Matrix._(this._j);
  final Map<String, Object?> _j;

  late final _albums = _j['albums'] as Map<String, Object?>;
  late final List<String> titles = _strings(_albums['title']);
  late final List<String> artists = _strings(_albums['artist']);
  late final List<int> own = _ints(_albums['own']);
  late final _people = _j['people'] as Map<String, Object?>;
  late final List<String> names = _strings(_people['name']);
  late final List<int> _n = _ints(_people['n']);
  late final List<String> roles = _strings(_j['roles']);
  late final _credits = _j['credits'] as Map<String, Object?>;
  late final List<int> _ca = _ints(_credits['album']), _cp = _ints(_credits['person']), _cr = _ints(_credits['role']);

  /// album -> [(person, role)]
  late final List<List<(int, String)>> creditsOf = () {
    final out = List.generate(titles.length, (_) => <(int, String)>[]);
    for (var k = 0; k < _ca.length; k++) {
      if (_ca[k] < out.length && _cr[k] < roles.length) out[_ca[k]].add((_cp[k], roles[_cr[k]]));
    }
    return out;
  }();

  /// person -> the albums they're on
  late final Map<int, Set<int>> _on = () {
    final out = <int, Set<int>>{};
    for (var k = 0; k < _ca.length; k++) {
      (out[_cp[k]] ??= {}).add(_ca[k]);
    }
    return out;
  }();

  late final Map<String, int> _byName = {
    for (var i = 0; i < titles.length; i++)
      if (i < own.length && own[i] == 1) '${plainName(artists[i])}\u0000${plainName(titles[i])}': i,
  };

  /// From the file desktop flacmn serves (gzipped JSON); null for one this app can't read.
  static Matrix? parse(List<int> gz) {
    try {
      final j = jsonDecode(utf8.decode(gzip.decode(gz)));
      if (j is! Map<String, Object?> || j['v'] != 1) return null;
      final m = Matrix._(j);
      // read the columns now, so a broken file fails here and not on a screen
      return m.creditsOf.length == m.titles.length && m.artists.length == m.titles.length ? m : null;
    } catch (_) {
      return null;
    }
  }

  static Matrix? load(String path) {
    try {
      return parse(File(path).readAsBytesSync());
    } on FileSystemException {
      return null;
    }
  }

  /// The matrix's copy of one of your albums, by its artist and title (as Search folds them), or null.
  int? find(String artist, String title) => _byName['${plainName(artist)}\u0000${plainName(title)}'];

  /// The credits of an album, grouped by role in the desktop's order ("Producer" -> ["Rick Rubin"]).
  Map<String, List<String>> credits(int album) {
    final out = <String, List<String>>{};
    for (final role in _weight.keys) {
      final ns = {
        for (final (p, r) in creditsOf[album])
          if (r == role) names[p],
      }.toList();
      if (ns.isNotEmpty) out[roleNames[role]!] = ns;
    }
    return out;
  }

  /// The albums nearest [album], at most [max]: by the credit embeddings when the file has them, else by the people
  /// they share. Albums you own come before ones you don't when they're as near.
  List<Connection> nearby(int album, {int max = 6}) {
    final scores = <int, double>{}, via = <int, Map<String, ({String name, String role, double w})>>{};
    for (final (person, role) in creditsOf[album]) {
      final others = _on[person] ?? const {};
      if (others.length < 2 || others.length > _hubMax) continue;
      final spread = math.log(2 + math.max(person < _n.length ? _n[person] : 0, others.length));
      for (final o in others) {
        if (o == album) continue;
        final theirs = creditsOf[o]
            .where((c) => c.$1 == person)
            .fold<double>(0, (best, c) => math.max(best, _weight[c.$2] ?? 0));
        final w = math.min(_weight[role] ?? 0.0, theirs) / spread;
        scores[o] = (scores[o] ?? 0) + w;
        final m = via[o] ??= {};
        final had = m[names[person]];
        if (had == null || had.w < w) m[names[person]] = (name: names[person], role: role, w: w);
      }
    }
    final near = _near(album);
    final ranked = scores.keys.toList()
      ..sort((a, b) {
        final byScore = scores[b]!.compareTo(scores[a]!);
        return byScore != 0 ? byScore : (b < own.length ? own[b] : 0).compareTo(a < own.length ? own[a] : 0);
      });
    final order = [...near.keys, ...ranked.where((o) => !near.containsKey(o))];
    List<({String name, String role})> people(int o) {
      final vs = via[o]?.values.toList() ?? [];
      vs.sort((a, b) => b.w.compareTo(a.w));
      return [for (final v in vs) (name: v.name, role: v.role)];
    }

    return [
      for (final o in order.take(max))
        Connection(o, titles[o], artists[o], o < own.length && own[o] == 1, people(o), near[o] ?? scores[o] ?? 0),
    ];
  }

  /// The credit embeddings' nearest albums ("near" in the file, best first), album -> score 0..1.
  Map<int, double> _near(int album) {
    final n = _j['near'];
    if (n is! Map) return const {};
    final a = _ints(n['album']), t = _ints(n['to']), s = _ints(n['score']);
    return {
      for (var k = 0; k < a.length && k < t.length; k++)
        if (a[k] == album) t[k]: (k < s.length ? s[k] : 0) / 100,
    };
  }
}

List<String> _strings(Object? v) => [for (final x in v as List? ?? const []) '${x ?? ''}'];
List<int> _ints(Object? v) => [for (final x in v as List? ?? const []) (x as num?)?.toInt() ?? 0];
