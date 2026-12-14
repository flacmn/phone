part of '../screens.dart';

/// flacmn's one list row, in place of Material's ListTile, so every list reads alike: a cover or glyph in
/// a 36 pt column, the title at the row size with the detail under it, something on the right, and the app's one
/// touch (the selected-row colour, or [press]: an album's colour for its songs).
class _Row extends StatelessWidget {
  const _Row({
    required this.title,
    this.detail,
    this.leading,
    this.trailing,
    this.onTap,
    this.selected = false,
    this.strong = false,
    this.dim = false,
    this.press,
    this.inset = 16,
    this.lines = 1,
    this.ink,
    this.wrap = false,
  });
  final String title;
  final bool wrap; // the whole title on as many lines as it takes, the trailing under it when the text is large
  final Color? ink; // its words' colour on a wash (the detail at 80 %)
  final String? detail;
  final Widget? leading, trailing;
  final VoidCallback? onTap;
  final bool selected, strong, dim;
  final Color? press;
  final double inset;
  final int lines; // the detail's

  @override
  Widget build(BuildContext context) {
    final ink = this.ink ?? _WashInk.of(context);
    final under = wrap && trailing != null && _AlbumRow.large(context);
    return Material(
      color: selected ? sel : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        highlightColor: press ?? ink?.withValues(alpha: 0.12),
        child: Semantics(
          button: onTap != null ? true : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: inset, vertical: 8),
              child: Row(
                children: [
                  if (leading != null) ...[
                    ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 36),
                      child: Center(widthFactor: 1, child: leading),
                    ),
                    const SizedBox(width: 14),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: wrap ? null : 1,
                          overflow: wrap ? null : TextOverflow.ellipsis,
                          style: (strong ? TextStyles.rowStrong : TextStyles.row).copyWith(
                            color: dim ? (_soft(context, ink) ?? ink3) : ink,
                          ),
                        ), // dim: the detail colour, 4.5:1
                        if (detail != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              detail!,
                              maxLines: wrap ? null : lines,
                              overflow: wrap ? null : TextOverflow.ellipsis,
                              style: TextStyles.detail.copyWith(color: _soft(context, ink)),
                            ),
                          ),
                        if (under) Align(alignment: Alignment.centerLeft, child: trailing),
                      ],
                    ),
                  ),
                  if (trailing != null && !under) ...[const SizedBox(width: 8), trailing!],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A press in an album's colour (albums and artists light up in it, not grey), light enough to
/// read the row through.
Color _pressIn(Album a) => scopeColour(a).withValues(alpha: 0.28);

/// A song lifted to be moved in Up Next or a playlist, lying flat, with no Material shadow under it: on paper tinted
/// with its album's colour; on a wash it stays on the wash, edged in the wash's ink, as its words are in that ink (on
/// the album's tint over paper a light ink read 1.3:1).
Widget _lifted(Collection c, String path, Widget child, {Color? wash}) {
  if (wash != null) {
    final side = BorderSide(color: inkOn(wash).withValues(alpha: 0.5));
    return Material(
      color: wash,
      shape: Border(top: side, bottom: side),
      child: child,
    );
  }
  final e = c.entry(path);
  return Material(
    color: e == null ? sel : Color.alphaBlend(scopeColour(e.album).withValues(alpha: 0.22), scr),
    child: child,
  );
}

/// The song playing, at the top of Up Next: a small Now playing card, its cover larger than the rows', with the
/// live scope (or the dot while paused) in the album's colour, as in the album.
class _Playing extends StatelessWidget {
  const _Playing({required this.c, required this.path, this.ink});
  final Collection c;
  final String path;
  final Color? ink; // on its album's wash: the wash's ink in place of the album's colour

  @override
  Widget build(BuildContext context) {
    final e = c.entry(path);
    if (e == null) return _SongRow(c: c, path: path, selected: true, ink: ink);
    // the title in the page's ink, and the album's colour only for the live scope or the dot, where it reads at 3:1 on
    // the paper (as the album's colour would be 1.37:1 on a yellow album, 1.00:1 on one with no cover), as
    // [sheetTint] does on a sheet
    final words = ink ?? _inkIn(context), colour = ink ?? markOn(scopeColour(e.album), scr);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Row(
        children: [
          CoverArt(c: c, album: e.album, size: 56),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  e.track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyles.rowStrong.copyWith(color: words),
                ),
                const SizedBox(height: 2),
                Text(
                  '${e.track.by(e.album)} · ${e.album.title}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyles.detail.copyWith(color: _soft(context, ink)),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Semantics(
            label: c.engine.playing ? 'Playing' : 'Paused',
            child: SizedBox.square(
              dimension: 20,
              child: c.engine.playing
                  ? ScopeView(collection: c, colour: colour, stroke: 1, calm: true)
                  : Center(
                      child: DecoratedBox(
                        decoration: BoxDecoration(color: colour, shape: BoxShape.circle),
                        child: const SizedBox.square(dimension: 9),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A sample rate as the formats write it: "48 kHz", "44.1 kHz" (not "48.0 kHz").
String _kHz(num hz) {
  final k = hz / 1000;
  return '${k == k.roundToDouble() ? k.toInt() : k.toStringAsFixed(1)}${nb}kHz';
}

class _Problem extends StatelessWidget {
  const _Problem(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
    child: Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: SpcIcon(Glyph.info, size: 16, color: _inkIn(context)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 13, color: _inkIn(context))),
          ),
        ],
      ),
    ),
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.text, {this.ink});
  final String text;
  final Color? ink;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Align(
      alignment: Alignment.centerLeft,
      child: Semantics(
        header: true,
        label: text,
        excludeSemantics: true,
        child: Text(text, style: TextStyles.caption.copyWith(color: _soft(context, ink ?? _WashInk.of(context)))),
      ),
    ),
  );
}

String _bytes(int n) => n >= 1e9 ? '${(n / 1e9).toStringAsFixed(1)} GB' : '${(n / 1e6).ceil()} MB';

/// Nothing to show: a heading, one grey line, then the actions, left-aligned from the top.
class _Empty extends StatelessWidget {
  const _Empty({required this.text, this.line, this.actions = const []});
  final String text;
  final String? line;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final on = _WashInk.of(context);
    return Align(
      alignment: Alignment.topLeft,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                text,
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: on ?? ink),
              ),
            ),
            if (line != null) ...[
              const SizedBox(height: 4),
              Text(line!, style: TextStyle(fontSize: 14, color: _soft(context, on) ?? ink3)),
            ],
            if (actions.isNotEmpty) ...[const SizedBox(height: 16), ...actions],
          ],
        ),
      ),
    );
  }
}
