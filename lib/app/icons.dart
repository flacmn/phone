/// The app's own icons, in place of Material's: desktop flacmn's thin outline icons (its js/ui.js `PATHS`), drawn on
/// the same 24-unit grid with 1.75 strokes, round ends and round joins, and no fill but where desktop fills (play,
/// pause, the previous and next triangles, a liked heart) (owner, 2026-11-30: desktop is the design reference; flat
/// charcoal shapes cut square, with 2.5 strokes, from 2026-10-27 until then). Glyphs desktop has no icon for are drawn
/// here in the same style. Drawn, not a font, so they take the colour and size of the IconTheme around them, as `Icon`
/// does.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

enum Glyph {
  play, pause, next, previous,                       // playback
  upNext, playNext, addToQueue, playing, ranked,
  more, add, close, search, chevron, down, check, swipe, delete, person,
  folder, laptop, computer, network, keyboard, storage, settings, refresh, document, info, speaker,
  heart, heartFilled,                                // Liked songs (2026-11-25): an outline, filled when liked
  image,                                             // an album without a cover, as desktop's card
  share, download,                                   // a playlist out (export) and in (import), 2026-12-04
  shuffle, repeat, repeatOne, sleep, clock,          // play modes and Recently played (2026-12-04)
}

/// Drop-in for `Icon`: size and colour default to the IconTheme (so IconButton's iconSize and color work).
class SpcIcon extends StatelessWidget {
  const SpcIcon(this.glyph, {super.key, this.size, this.color, this.semanticLabel});

  final Glyph glyph;
  final double? size;
  final Color? color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final t = IconTheme.of(context);
    final s = size ?? t.size ?? 24;
    final c = color ?? t.color ?? const Color(0xFF2E2E33);
    final icon = Center(widthFactor: 1, heightFactor: 1,       // its own size even in a tight box, as Icon
        child: SizedBox.square(dimension: s, child: CustomPaint(painter: _Painter(glyph, c))));
    return semanticLabel == null
        ? ExcludeSemantics(child: icon)
        : Semantics(label: semanticLabel, child: ExcludeSemantics(child: icon));
  }
}

/// The stroke's width on the 24-unit grid, as desktop's `.icon` (app.css: stroke-width 1.75).
const glyphStroke = 1.75;

class _Painter extends CustomPainter {
  _Painter(this.glyph, this.colour);

  final Glyph glyph;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);                       // drawn on desktop's 24-unit grid (its SVGs' viewBox)
    final (f, s) = shapes(glyph);
    canvas.drawPath(f, Paint()..color = colour..isAntiAlias = true);
    canvas.drawPath(s, Paint()
      ..color = colour
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke
      ..strokeWidth = glyphStroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round);
  }

  @override
  bool shouldRepaint(_Painter old) => old.glyph != glyph || old.colour != colour;
}

/// (filled, stroked) paths on the 24-unit grid. Strokes are [glyphStroke] wide with round ends and joins. Where
/// desktop has the icon, its path is copied as written (`PATHS` in its js/ui.js; the name in the comment).
(Path, Path) shapes(Glyph g) {
  final f = Path(), s = Path();
  switch (g) {
    case Glyph.play:                                   // play, filled; its outline rounds the corners
      svgPath(f, 'M7 4.5v15l12.5-7.5z');
      svgPath(s, 'M7 4.5v15l12.5-7.5z');
    case Glyph.pause:                                  // pause, filled
      _rect(f, 6, 4.5, 4, 15, 1);
      _rect(f, 14, 4.5, 4, 15, 1);
    case Glyph.next:                                   // next: the triangle filled, the bar stroked
      svgPath(f, 'M5 5v14l10-7z');
      svgPath(s, 'M5 5v14l10-7zM18 5v14');
    case Glyph.previous:                               // prev
      svgPath(f, 'M19 5v14L9 12z');
      svgPath(s, 'M19 5v14L9 12zM6 5v14');
    case Glyph.upNext:                                 // upnext: the Queue
      svgPath(s, 'M4 6.5h12M4 11.5h12M4 16.5h7m4-2.5 5 3-5 3z');
    case Glyph.playNext:                               // (new) a play mark over the next line, the queue under it
      svgPath(s, 'M4 4.5l5 3-5 3zM12.5 7.5h7.5M4 14h16M4 19h16');
    case Glyph.addToQueue:                             // (new) the queue's lines and a plus at its foot
      svgPath(s, 'M4 6.5h16M4 11.5h9M4 16.5h7M17.5 12.5v7M14 16h7');
    case Glyph.playing:                                // bars
    case Glyph.ranked:
      svgPath(s, 'M6 19v-6M12 19V6M18 19v-9');
    case Glyph.more:                                   // more
      _circle(_circle(_circle(s, 5, 12, 1), 12, 12, 1), 19, 12, 1);
    case Glyph.add:                                    // plus
      svgPath(s, 'M12 6v12M6 12h12');
    case Glyph.close:                                  // x
      svgPath(s, 'M6 6l12 12M18 6 6 18');
    case Glyph.search:                                 // search
      _circle(s, 11, 11, 7);
      svgPath(s, 'm20 20-4-4');
    case Glyph.chevron:                                // forward
      svgPath(s, 'm9.5 6 6 6-6 6');
    case Glyph.down:                                   // chevron
      svgPath(s, 'm7 10 5 5 5-5');
    case Glyph.check:                                  // check
      svgPath(s, 'm5 12.5 4.5 4.5L19 7.5');
    case Glyph.swipe:                                  // (new) either way: right queues, left plays next
      svgPath(s, 'M4 12h16M16 8l4 4-4 4M8 8l-4 4 4 4');
    case Glyph.delete:                                 // trash
      svgPath(s, 'M4.5 7h15M9.5 7V4.5h5V7M6.5 7l1 13h9l1-13');
    case Glyph.person:                                 // (new) a head and shoulders
      _circle(s, 12, 8, 3.5);
      svgPath(s, 'M5 20a7 7 0 0 1 14 0');
    case Glyph.folder:                                 // folder
      svgPath(s, 'M3.5 6.5a1 1 0 0 1 1-1h5l2 2.5h8a1 1 0 0 1 1 1v9.5a1 1 0 0 1-1 1h-15a1 1 0 0 1-1-1z');
    case Glyph.laptop:                                 // (new) a screen over a base
      _rect(s, 5, 5.5, 14, 10, 1);
      svgPath(s, 'M3 18.5h18');
    case Glyph.computer:                               // (new) a monitor on its stand
      _rect(s, 3.5, 4.5, 17, 11.5, 1);
      svgPath(s, 'M12 16v3.5M8 19.5h8');
    case Glyph.network:                                // (new) three machines joined
      _circle(_circle(_circle(s, 12, 5, 2), 5.5, 19, 2), 18.5, 19, 2);
      svgPath(s, 'M12 7v5M5.5 17v-5h13v5');
    case Glyph.keyboard:                               // (new) keys and a space bar
      _rect(s, 2.5, 6, 19, 12, 1.5);
      svgPath(s, 'M6.5 10h.1M10 10h.1M14 10h.1M17.5 10h.1M8.5 14h7');
    case Glyph.storage:                                // (new) a memory card, its corner cut
      svgPath(s, 'M9.5 3.5h8a1 1 0 0 1 1 1v15a1 1 0 0 1-1 1h-11a1 1 0 0 1-1-1V7.5zM10 7.5v2M12.75 7.5v2M15.5 7.5v2');
    case Glyph.settings:                               // sliders
      svgPath(s, 'M4 7h10M18 7h2M4 17h4M12 17h8');
      _circle(_circle(s, 16, 7, 2), 10, 17, 2);
    case Glyph.refresh:                                // refresh
      svgPath(s, 'M19.5 12a7.5 7.5 0 1 1-2.2-5.3M19.5 4.5v4h-4');
    case Glyph.document:                               // (new) a page, its corner folded, two lines
      svgPath(s, 'M14 3.5H7a1 1 0 0 0-1 1v15a1 1 0 0 0 1 1h10a1 1 0 0 0 1-1v-12zM14 3.5v4h4M9 12.5h6M9 16h6');
    case Glyph.info:                                   // info
      _circle(s, 12, 12, 9);
      svgPath(s, 'M12 11v5.5M12 7.6v.1');
    case Glyph.speaker:                                // (new) a speaker's box: the cone and the tweeter over it
      _rect(s, 5.5, 2.5, 13, 19, 1.5);
      _circle(_circle(s, 12, 14.5, 3.5), 12, 7, 1);
    case Glyph.heart:                                  // heart
      svgPath(s, _heart);
    case Glyph.heartFilled:                            // heart, as desktop's .heart.liked (filled)
      svgPath(f, _heart);
      svgPath(s, _heart);
    case Glyph.share:                                  // (new) download turned up: an arrow out of a tray
      svgPath(s, 'M12 15V4M7 8.5l5-5 5 5M5 20h14');
    case Glyph.download:                               // download
      svgPath(s, 'M12 4v11M7 10.5l5 5 5-5M5 20h14');
    case Glyph.image:                                  // image
      _rect(s, 3.5, 4.5, 17, 15, 1.5);
      _circle(s, 9, 10, 1.6);
      svgPath(s, 'm4 18 5-5 4 4 3-3 4.5 4.5');
    case Glyph.shuffle:                                // (new) two paths crossing, each ending in an arrow
      svgPath(s, 'M4 7h3c4.5 0 6.5 10 11 10h2M4 17h3c1.7 0 2.9-1.4 3.9-3.1M13.1 10.1C14.1 8.4 15.3 7 17 7h3'
          'M17.5 4.5 20 7l-2.5 2.5M17.5 14.5 20 17l-2.5 2.5');
    case Glyph.repeat:                                 // (new) a loop of two arrows
      svgPath(s, 'M4.5 11V9.5A2.5 2.5 0 0 1 7 7h12.5M17 4.5 19.5 7 17 9.5'
          'M19.5 13v1.5a2.5 2.5 0 0 1-2.5 2.5H4.5M7 19.5 4.5 17 7 14.5');
    case Glyph.repeatOne:                              // (new) the loop with a 1 inside: the song again
      svgPath(s, 'M4.5 11V9.5A2.5 2.5 0 0 1 7 7h12.5M17 4.5 19.5 7 17 9.5'
          'M19.5 13v1.5a2.5 2.5 0 0 1-2.5 2.5H4.5M7 19.5 4.5 17 7 14.5M11 10.8l1.3-.9v4.3');
    case Glyph.sleep:                                  // (new) a crescent moon
      svgPath(s, 'M19.5 14.2A7.8 7.8 0 1 1 9.8 4.5a6.2 6.2 0 0 0 9.7 9.7z');
    case Glyph.clock:                                  // clock
      _circle(s, 12, 12, 8.5);
      svgPath(s, 'M12 7.5V12l3 2');
  }
  return (f, s);
}

const _heart = 'M12 20 4.3 12.6C2.2 10.5 2.3 7.2 4.6 5.5 6.8 3.9 9.9 4.4 12 7c2.1-2.6 5.2-3.1 7.4-1.5 2.3 1.7 2.4 5 .3 7.1z';

Path _rect(Path p, double x, double y, double w, double h, double r) =>
    p..addRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r)));
Path _circle(Path p, double x, double y, double r) => p..addOval(Rect.fromCircle(center: Offset(x, y), radius: r));

/// Adds an SVG path's `d` to [p]: the commands desktop's icons use (M, L, H, V, C, A and Z, absolute and relative, a
/// command's letter left out when it repeats, an M's further pairs drawn as lines).
Path svgPath(Path p, String d) {
  final tokens = RegExp(r'[MmLlHhVvCcAaZz]|-?(?:\d+\.\d*|\.\d+|\d+)(?:e-?\d+)?').allMatches(d).map((m) => m[0]!).toList();
  var i = 0, cmd = 'M';
  var x = 0.0, y = 0.0, sx = 0.0, sy = 0.0;
  bool isCmd(String t) => RegExp(r'^[A-Za-z]$').hasMatch(t);
  double n() => double.parse(tokens[i++]);
  while (i < tokens.length) {
    if (isCmd(tokens[i])) cmd = tokens[i++];
    final rel = cmd == cmd.toLowerCase();
    final ox = rel ? x : 0.0, oy = rel ? y : 0.0;
    switch (cmd.toUpperCase()) {
      case 'M':
        x = ox + n();
        y = oy + n();
        p.moveTo(x, y);
        sx = x;
        sy = y;
        cmd = rel ? 'l' : 'L';                         // further pairs are lines
      case 'L':
        x = ox + n();
        y = oy + n();
        p.lineTo(x, y);
      case 'H':
        x = ox + n();
        p.lineTo(x, y);
      case 'V':
        y = oy + n();
        p.lineTo(x, y);
      case 'C':
        final x1 = ox + n(), y1 = oy + n(), x2 = ox + n(), y2 = oy + n();
        x = ox + n();
        y = oy + n();
        p.cubicTo(x1, y1, x2, y2, x, y);
      case 'A':
        final rx = n(), ry = n(), turn = n(), large = n() != 0, sweep = n() != 0;
        x = ox + n();
        y = oy + n();
        p.arcToPoint(Offset(x, y), radius: Radius.elliptical(rx, ry), rotation: turn * math.pi / 180,
            largeArc: large, clockwise: sweep);
      case 'Z':
        p.close();
        x = sx;
        y = sy;
        if (i < tokens.length && !isCmd(tokens[i])) cmd = 'L';
    }
  }
  return p;
}

/// The one back arrow (audit 2026-12-03, P2-2: Albums drew a thick "←", the pages under it Material's or iOS's thin
/// one, one tap apart): the thicker arrow the owner chose for Albums and Artists (2026-11-10: "a thicker off white back
/// button"), 3.2 strokes with round ends on a 24-unit grid, in the IconTheme's colour. Every [BackButton] draws it
/// (the theme's `actionIconTheme`).
class BackGlyph extends StatelessWidget {
  const BackGlyph({super.key, this.color});
  final Color? color;

  @override
  Widget build(BuildContext context) => SizedBox.square(dimension: 24, child: CustomPaint(
      painter: _BackPainter(color ?? IconTheme.of(context).color ?? const Color(0xFF2E2E33))));
}

class _BackPainter extends CustomPainter {
  _BackPainter(this.colour);
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final pen = Paint()
      ..color = colour
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(Path()
      ..moveTo(20, 12)..lineTo(4.5, 12)
      ..moveTo(11, 5)..lineTo(4, 12)..lineTo(11, 19), pen);
  }

  @override
  bool shouldRepaint(_BackPainter old) => old.colour != colour;
}
