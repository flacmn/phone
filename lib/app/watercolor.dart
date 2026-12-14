/// A band of colour painted like a watercolour wash. Drawn, not an image: the album's own colour laid evenly and
/// flat, as on the deck.
/// Each band is seeded by its album, so it looks the same every time it's drawn.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// How many washes have been painted (test/speed_test.dart counts them per frame).
@visibleForTesting
int watercolorPaints = 0;

class Watercolor extends CustomPainter {
  Watercolor(this.colour, this.seed);
  final Color colour;
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    watercolorPaints++;
    if (size.isEmpty) return;
    // the album's colour laid flat, edge to edge: one rectangle (no blooms, no darker edge, no paper texture).
    canvas.drawRect(Offset.zero & size, Paint()..color = colour);
  }

  @override
  bool shouldRepaint(Watercolor old) => old.colour != colour || old.seed != seed;
}

/// Words on a band: near-black on a light colour, paper on a dark one, whichever stands out more against it by WCAG's
/// contrast ratio. (They cross over at a luminance of about 0.18; near-black reads at 4.2:1 or better on every colour,
/// paper or near-black whichever is chosen.)
///
/// Where neither reaches WCAG AA's 4.5:1 (luminance about 0.16 to 0.20: mid blues, violets, some greens), pure black
/// or white instead, whichever reads better: 4.58:1 or more on every colour.
Color inkOn(Color band) {
  final dark = contrastRatio(_nearBlack, band), light = contrastRatio(_paperInk, band);
  if (math.max(dark, light) >= 4.5) return dark >= light ? _nearBlack : _paperInk;
  return contrastRatio(_black, band) >= contrastRatio(_white, band) ? _black : _white;
}

/// Whether [inkOn] gives a light ink on [band] (the band is dark).
bool lightInkOn(Color band) => inkOn(band).computeLuminance() > 0.5;

const _nearBlack = Color(0xFF0F0D1A),
    _paperInk = Color(0xFFF6F4EE),
    _black = Color(0xFF000000),
    _white = Color(0xFFFFFFFF);

/// Details on a band: [inkOn] at 82 % (desktop's `detailOn`), or stronger where that would fall under WCAG AA's 4.5:1
/// for small text (the ink itself at most).
Color detailOn(Color band) {
  final ink = inkOn(band);
  for (final a in const [0.82, 0.85, 0.9, 0.95]) {
    final c = ink.withValues(alpha: a);
    if (contrastRatio(Color.alphaBlend(c, band), band) >= 4.5) return c;
  }
  return ink;
}

/// WCAG 2's contrast ratio between two opaque colours, 1 to 21.
double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}
