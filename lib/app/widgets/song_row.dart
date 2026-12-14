part of '../screens.dart';

/// A song from anywhere in the library: its cover, title, and artist · album. One that's gone from the library (its
/// folder forgotten, or the file moved) shows greyed and is skipped when played.
class _SongRow extends StatelessWidget {
  const _SongRow({required this.c, required this.path, this.onTap, this.selected = false, this.ink, this.mark = false});
  final Collection c;
  final String path;
  final VoidCallback? onTap;
  final bool selected;
  final Color? ink; // on a wash (Up Next)
  final bool mark; // the song playing shows as playing (Search, a playlist)

  @override
  Widget build(BuildContext context) {
    final e = c.entry(path);
    if (e == null) return _Row(title: path.split('/').last, detail: 'Not in the library', dim: true, ink: ink);
    if (mark && c.isNow(path)) {
      // the song playing: on a band of its album's colour, bold, with the small live scope beside its length, as an
      // album's song playing is
      final band = scopeColour(e.album), on = inkOn(band);
      return _Wash(
        colour: band,
        seed: path.hashCode,
        child: _WashInk(
          ink: on,
          wash: band,
          child: _Row(
            ink: on,
            strong: true,
            leading: CoverArt(c: c, album: e.album, size: 36, semantics: false),
            title: e.track.title,
            detail: '${e.track.by(e.album)} · ${e.album.title}',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _NowMark(c: c, colour: on),
                const SizedBox(width: 10),
                Text(fmtTime(e.track.dur), style: TextStyles.label.copyWith(fontSize: 13, color: detailOn(band))),
              ],
            ),
            press: on.withValues(alpha: 0.12),
            onTap: onTap,
          ),
        ),
      );
    }
    return _Row(
      ink: ink,
      selected: selected,
      leading: CoverArt(c: c, album: e.album, size: 36, semantics: false),
      title: e.track.title,
      detail: '${e.track.by(e.album)} · ${e.album.title}',
      trailing: Text(
        fmtTime(e.track.dur),
        style: TextStyles.label.copyWith(fontSize: 13, color: _soft(context, ink ?? _WashInk.of(context))),
      ),
      press: ink == null ? _pressIn(e.album) : ink!.withValues(alpha: 0.12),
      onTap: onTap,
    );
  }
}

/// Says what was just removed, with Undo for 4 s (until used, with VoiceOver on).
Future<SnackBarClosedReason> _undo(BuildContext context, String what, VoidCallback undo) =>
    _note(context, what, undo: undo);

/// A short note floating above the playing bar, a dark rounded pill as iOS shows one (not Android's bar along the
/// bottom); with [undo], an Undo. It goes by itself after [noteTime]: Flutter keeps a note with an action up until
/// it's dismissed unless told not to (`persist`). With VoiceOver on, Undo stays up until the next note or it's used
/// (4 s is too short to reach it, WCAG 2.2.1); 4 s otherwise.
/// What it gives back says how the note went ([SnackBarClosedReason.action]: Undo was used).
Future<SnackBarClosedReason> _note(BuildContext context, String what, {VoidCallback? undo}) {
  final reader = MediaQuery.maybeAccessibleNavigationOf(context) ?? false;
  return (ScaffoldMessenger.of(context)..hideCurrentSnackBar())
      .showSnackBar(
        SnackBar(
          content: Text(what),
          duration: undo != null ? noteTime : const Duration(seconds: 3),
          persist: undo != null && reader,
          action: undo == null ? null : SnackBarAction(label: 'Undo', onPressed: undo),
        ),
      )
      .closed;
}

/// How long a note with Undo stays up.
const noteTime = Duration(seconds: 4);

/// Whether an album is one desktop flacmn converted to save space ("Album (AAC 256)"), so its format reads as a
/// choice rather than a fault.
bool sentSmaller(String dir) =>
    RegExp(r'\((AAC|MP3|FLAC|ALAC) [^()]*\)$').hasMatch(p.basename(dir)) && dir.contains('/$receiveFolder/');

/// "…": Play Next, Add to Queue, Add to Playlist and the artist, for one song or a whole album.
class _MoreButton extends StatelessWidget {
  const _MoreButton({required this.c, required this.paths, required this.what, this.colour = ink3, this.album});
  final Collection c;
  final List<String> paths;
  final String what;
  final Color colour;
  final Album? album;

  @override
  Widget build(BuildContext context) => IconButton(
    icon: SpcIcon(Glyph.more, color: colour),
    tooltip: 'More for $what',
    onPressed: () => _songActions(context, c, paths, what, album: album),
  );
}

/// An album's [colour] as a mark (the live scope, the paused dot) on [page]: itself where it reads at 3:1 or more
/// (WCAG 1.4.11, non-text), else charcoal.
Color markOn(Color colour, Color page) => contrastRatio(colour, page) >= 3 ? colour : ink;

/// Play Next's colour on a paper sheet: [tint] where it reads at 3:1 or more on the sheet's raised paper, else
/// charcoal. (A song's or an album's sheet is in the album's colour, everything on it in its ink.)
Color sheetTint(Color? tint) => tint != null && contrastRatio(tint, raised) >= 3 ? tint : purple;
