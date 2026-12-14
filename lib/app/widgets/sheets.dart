part of '../screens.dart';

/// The actions for a song or an album in flacmn's sheet: what it is at the top, the actions, and Cancel apart, all in
/// the album's colour, painted as its wash, the words and icons in its ink.
Future<void> _songActions(
  BuildContext context,
  Collection c,
  List<String> paths,
  String what, {
  Album? album,
  Track? track,
}) async {
  final e = paths.length == 1 ? c.entry(paths.first) : null;
  final a = album ?? e?.album, artist = a == null ? null : c.artistOf(a);
  final by = track != null && a != null
      ? '${track.by(a)} · ${a.title}'
      : e != null
      ? '${e.track.by(e.album)} · ${e.album.title}'
      : a?.artist ?? '';
  final wash = a == null ? null : scopeColour(c.latest(a)), on = wash == null ? ink : inkOn(wash);
  final r = await _sheet<VoidCallback>(
    context,
    title: what,
    detail: by.isEmpty ? null : by,
    art: a == null ? null : CoverArt(c: c, album: a, size: 44),
    wash: wash,
    acts: [
      (
        icon: Glyph.playNext,
        label: 'Play Next',
        value: () => _queued(context, c, paths, next: true),
        colour: wash == null ? purple : on,
      ),
      (icon: Glyph.addToQueue, label: 'Add to Queue', value: () => _queued(context, c, paths, next: false), colour: on),
      (icon: Glyph.add, label: 'Add to Playlist…', value: () => _addToPlaylist(context, c, paths), colour: on),
      if (paths.length == 1) // the heart (Liked songs)
        c.isLiked(paths.first)
            ? (icon: Glyph.heartFilled, label: 'Unlike', value: () => c.setLiked(paths.first, false), colour: on)
            : (icon: Glyph.heart, label: 'Like', value: () => c.setLiked(paths.first, true), colour: on),
      if (artist != null)
        (
          icon: Glyph.person,
          label: 'Go to ${artist.name}',
          value: () => _open(context, ArtistScreen(c: c, name: artist.name, albums: artist.albums)),
          colour: on,
        ),
    ],
  );
  if (r != null && context.mounted) r.value();
}

/// One action in a [_sheet]: its glyph, its words, what choosing it gives back, and its colour (red: it deletes).
typedef _Act<T> = ({Glyph icon, String label, T value, Color colour});

/// flacmn's one sheet for a set of actions, in place of Material's bottom sheet and iOS's action sheet:
/// what it's for at the top (a cover or glyph and two lines), the actions as large rows with their glyphs, and Cancel
/// apart. Gives back the chosen action's value (in a record, as it may itself be null), or null on Cancel.
/// With [wash], the sheet and Cancel are painted in that colour, their words in its ink.
Future<({T value})?> _sheet<T>(
  BuildContext context, {
  required String title,
  String? detail,
  Widget? art,
  required List<_Act<T>> acts,
  Color? wash,
}) => showModalBottomSheet<({T value})>(
  context: context,
  backgroundColor: Colors.transparent,
  elevation: 0,
  isScrollControlled: true, // taller than the default nine-sixteenths on a small or sideways phone
  builder: (sheet) {
    final on = wash == null ? ink : inkOn(wash);
    Widget act(_Act<T> x) => InkWell(
      onTap: () => Navigator.pop(sheet, (value: x.value)),
      highlightColor: wash == null ? null : on.withValues(alpha: 0.12),
      // a button to VoiceOver, as every other row
      child: Semantics(
        button: true,
        child: Container(
          // 54 high, taller at a large text size, where an action takes two lines rather than being cut short
          constraints: const BoxConstraints(minHeight: 54),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: wash == null ? sel : on.withValues(alpha: 0.18))),
          ),
          child: Row(
            children: [
              SpcIcon(x.icon, size: 22, color: x.colour),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  x.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 17, color: x.colour == red ? red : on),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    // paper, or the album's wash (painted, as its pages are)
    Widget surface(int seed, Widget child) => wash == null
        ? DecoratedBox(
            decoration: BoxDecoration(color: raised, borderRadius: BorderRadius.circular(corner)),
            child: child,
          )
        : CustomPaint(painter: Watercolor(wash, seed ^ wash.toARGB32()), child: child);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(corner),
                child: surface(
                  3,
                  Material(
                    type: MaterialType.transparency,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                          child: Row(
                            children: [
                              if (art != null) ...[
                                SizedBox(width: 44, child: Center(child: art)),
                                const SizedBox(width: 12),
                              ],
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: on),
                                    ),
                                    if (detail != null)
                                      Text(
                                        detail,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyles.detail.copyWith(color: wash == null ? null : detailOn(wash)),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        Flexible(
                          child: SingleChildScrollView(child: Column(children: [for (final x in acts) act(x)])),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(corner),
              child: surface(
                4,
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: double.infinity, minHeight: 56),
                  child: TextButton(
                    style: TextButton.styleFrom(
                      backgroundColor: wash == null ? raised : Colors.transparent,
                      foregroundColor: on,
                      overlayColor: wash == null ? null : on,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(corner)),
                      textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, fontFamily: font),
                    ),
                    onPressed: () => Navigator.pop(sheet),
                    child: const Text('Cancel'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  },
);

Future<void> _addToPlaylist(BuildContext context, Collection c, List<String> paths) async {
  final e = paths.length == 1 ? c.entry(paths.first) : null;
  final chosen = await _sheet<Playlist?>(
    context,
    title: 'Add to Playlist',
    detail: paths.length == 1 ? e?.track.title : '${paths.length} songs',
    art: e == null ? null : CoverArt(c: c, album: e.album, size: 44),
    acts: [
      (icon: Glyph.add, label: 'New playlist…', value: null, colour: ink),
      for (final pl in c.playlists.where((pl) => !isLikedList(pl))) // Liked songs has the heart
        (icon: Glyph.upNext, label: pl.name, value: pl, colour: ink),
    ],
  );
  if (chosen == null || !context.mounted) return;
  Playlist? pl = chosen.value;
  if (pl == null) {
    final name = await _askName(context, 'New playlist');
    if (name == null || !context.mounted) return;
    pl = c.newPlaylist(name);
  }
  c.addToPlaylist(pl, paths);
  if (context.mounted) {
    _note(context, 'Added to ${pl.name}');
  }
}
