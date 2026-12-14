part of '../screens.dart';

/// An album's or a song's quality, quietly: a dot (green for lossless and hi-res, grey for lossy) and the words, with the
/// format after them when given. On its own ([short]), just the dot and the format, as the lists show it.
class QualityPill extends StatelessWidget {
  const QualityPill(this.q, {super.key, this.detail = '', this.short = false, this.label, this.ink});
  final String q;
  final Color? ink; // the words' colour (on a band, near-black)
  final String detail;
  final bool short;
  final AlbumLabel? label; // where the album came from and what its check found (labels.dart)

  @override
  Widget build(BuildContext context) {
    final shown = shownQuality(q, label);
    final detail = withUnits(this.detail); // every number with its unit
    final more = [
      if (shown.source.isNotEmpty) shown.source,
      if (detail.isNotEmpty) detail,
      if (shown.note.isNotEmpty) shown.note,
    ].join(' · ');
    // a list shows just the format, unless the album's source or check has something to say
    final known = shown.source.isNotEmpty || shown.note.isNotEmpty;
    final text = short && detail.isNotEmpty && !known
        ? detail
        : short && known
        ? [shown.word, if (detail.isNotEmpty) detail].join(' · ')
        : [shown.word, if (more.isNotEmpty) more].join(' · ');
    return Semantics(
      label: short ? [shown.word, if (more.isNotEmpty) more].join(', ') : text,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: shown.q == 'lossy' ? faint : green, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ink == null ? TextStyles.label : TextStyles.label.copyWith(color: ink),
            ),
          ),
        ],
      ),
    );
  }
}

/// The large-text switch the album rows and the lists use.
abstract final class _AlbumRow {
  /// From about twice the text size (AX3 and up) a row drops its cover, which is on the album's page anyway, so the
  /// title has the width, and wraps to two lines.
  static bool large(BuildContext context) => MediaQuery.textScalerOf(context).scale(10) >= 20;
}

/// A card's quality: a dot and one plain word, the quality words of all three apps: "Hi-res", "Lossless" or
/// "Compressed" as [shownQuality] gives them (what desktop's check found counts, the source label is left to the
/// album's page), or "Mixed" when its songs are lossless and lossy both. `dot`: "good" (green) or "grey".
({String dot, String word}) cardQuality(Album a, AlbumLabel? l) {
  final qs = {
    for (final t in a.tracks)
      if (t.quality.isNotEmpty) t.quality,
  };
  if (qs.contains('lossy') && qs.length > 1) return (dot: 'grey', word: 'Mixed');
  final shown = shownQuality(a.quality, l);
  return (dot: shown.q == 'lossy' ? 'grey' : 'good', word: shown.word);
}

/// The line under the artist in Albums and an artist's albums: the quality's dot and word ([cardQuality]), then where the
/// album is, "Downloaded" (on the phone) or "flacmn stream" (the wordmark, as on the album's page), all one size and
/// with no box round them.
class _Where extends StatelessWidget {
  const _Where({required this.album, required this.colour, this.streaming = false, this.away = false});
  final Album album;
  final Color colour;
  // streamed from a Deck the last try couldn't reach: "Out of reach" in place of the stream mark
  final bool away;
  // "Downloaded" only once a deck or server streams to the phone: before that every album is on it and the word tells
  // nothing
  final bool streaming;

  static const _size = 12.0;

  // the quality alone on a card: where an
  // album is (Downloaded, flacmn stream, Out of reach) is on its page only
  @override
  Widget build(BuildContext context) {
    final style = TextStyles.label.copyWith(color: colour, fontSize: _size, height: 1);
    final card = cardQuality(album, albumLabels.of(album.dir)), fmt = card.word;
    if (fmt.isEmpty) return const SizedBox.shrink();
    return Semantics(
      label: fmt,
      excludeSemantics: true,
      child: Row(
        key: const ValueKey('where-quality'),
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: card.dot == 'grey' ? faint : green, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(fmt, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
          ),
        ],
      ),
    );
  }
}
