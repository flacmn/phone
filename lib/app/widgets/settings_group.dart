part of '../screens.dart';

/// iOS's grouped list: a caption over a rounded group of cells, and a short footer under it.
class _GroupCaption extends StatelessWidget {
  const _GroupCaption(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
    child: Semantics(
      header: true,
      label: text, // a small grey label, read as written
      child: ExcludeSemantics(
        child: Text(text, style: TextStyles.caption.copyWith(color: _soft(context, _WashInk.of(context)))),
      ),
    ),
  );
}

/// Settings › Licences: the trademark and the code's licence (TRADEMARKS.md, LICENSE).
const _legalese =
    '© 2026 specmn studio. flacmn™ and the mn mark are trademarks of specmn studio. '
    'Open code under the Apache License 2.0.';

class _GroupFooter extends StatelessWidget {
  const _GroupFooter(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
    child: Text(text, style: TextStyle(fontSize: 13, color: _soft(context, _WashInk.of(context)) ?? ink3)),
  );
}

class _Group extends StatelessWidget {
  const _Group({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final wash = _WashInk.washOf(context);
    if (wash == null) {
      return Container(
        decoration: BoxDecoration(color: raised, borderRadius: BorderRadius.circular(corner)),
        clipBehavior: Clip.antiAlias,
        child: Material(type: MaterialType.transparency, child: _cells(null)),
      );
    }
    // on a wash, the group is the album's colour too, a shade lighter on a dark wash or darker on
    // a light one so it stands out as something to press, painted as its own wash, its cells in that wash's ink
    final hsl = HSLColor.fromColor(wash), dark = lightInkOn(wash);
    final card = hsl.withLightness((hsl.lightness + (dark ? 0.07 : -0.07)).clamp(0.0, 1.0)).toColor();
    final on = inkOn(card);
    return ClipRRect(
      borderRadius: BorderRadius.circular(corner),
      child: CustomPaint(
        painter: Watercolor(card, children.length * 31 + card.toARGB32()),
        child: _WashInk(
          ink: on,
          wash: card,
          child: Material(type: MaterialType.transparency, child: _cells(on.withValues(alpha: 0.2))),
        ),
      ),
    );
  }

  Widget _cells(Color? divider) => Column(
    children: [
      for (final (i, cell) in children.indexed) ...[if (i > 0) Divider(height: 1, indent: 52, color: divider), cell],
    ],
  );
}

class _Cell extends StatelessWidget {
  const _Cell({
    this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.chevron = false,
    this.iconColour = ink,
    this.titleColour = ink,
    this.selected,
  });
  final Glyph? icon;
  final bool? selected; // one of a choice (Streaming quality): read out as selected or not
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool chevron;
  final Color iconColour, titleColour;

  @override
  Widget build(BuildContext context) {
    // on a group painted in the album's colour, everything in its ink (the purple accents too)
    final on = _WashInk.of(context);
    final iconColour = on ?? this.iconColour, titleColour = on ?? this.titleColour;
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: selected != null ? true : null,
      child: InkWell(
        onTap: onTap,
        highlightColor: on?.withValues(alpha: 0.12),
        child: Semantics(
          button: onTap != null ? true : null,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: subtitle == null ? 48 : 60),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  if (icon != null) ...[
                    SpcIcon(
                      icon!,
                      size: 22,
                      color: onTap == null && trailing == null && subtitle == null
                          ? (on?.withValues(alpha: 0.3) ?? line)
                          : iconColour,
                    ),
                    const SizedBox(width: 14),
                  ],
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(title, style: TextStyle(fontSize: 16, color: titleColour)),
                          if (subtitle != null)
                            Text(subtitle!, style: TextStyle(fontSize: 13, color: _soft(context, on) ?? ink3)),
                          // at twice the text size and up, the trailing button goes under the title, as iOS's own
                          // Settings does, so the title keeps the width
                          if (trailing != null && _AlbumRow.large(context))
                            Align(alignment: Alignment.centerLeft, child: trailing),
                        ],
                      ),
                    ),
                  ),
                  if (!_AlbumRow.large(context)) ?trailing,
                  // the detail colour: 3:1 on any group, ink3 on paper (faint read 2.5:1)
                  if (chevron) SpcIcon(Glyph.chevron, color: _soft(context, on) ?? ink3),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
