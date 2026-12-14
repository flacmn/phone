/// flacmn's look, from the spcmn design language (spcmn `brand/DESIGN-LANGUAGE.md` and
/// `brand/design-research/BASELINE.md`, 2026-11-02; values from `brand/tokens.css`, owner 2026-11-09, as desktop flacmn):
/// charcoal on paper, stone for quiet fills, the 25 % tint for hairlines, no hue of its own (owner, 2026-11-18: no flacmn blue; what isn't an album is paper
/// and charcoal, states aside), 2 px corners on rectangles, states in their own colours and always with a word,
/// TeX Gyre Heros for words and IBM Plex Mono for labels and numbers. The album's colour stays for its scope.
/// Quality shows alike for lossless and hi-res (neither is ranked above the other).
library;

import 'package:flutter/material.dart';

import 'icons.dart';

const scr = Color(0xFFF6F4EE);       // paper: every background
const sel = Color(0xFFE6E2D8);       // stone: a selected or pressed row, quiet fills
const line = Color(0xFFC4C2BF);      // tint-25: hairlines and dividers
const sunk = Color(0xFFEAE8E3);      // tint-6, desktop's --surface-sunk: a cover-less tile on paper, so it keeps its edge
const raised = Color(0xFFFCFBF8);    // a group or sheet lifted off the paper
const ink = Color(0xFF2E2E33);       // charcoal: marks, buttons, titles
const longText = Color(0xFF0F0D1A);  // long text
const ink2 = Color(0xFF2E2E33);
const ink3 = Color(0xFF6A696B);      // tint-70, secondary text: 4.96:1 on paper (WCAG AA for small text)
const faint = Color(0xFFA3A1A8);     // a lossy dot, a chevron: never text
const purple = ink;                  // the accent: charcoal (owner, 2026-11-18: no flacmn blue; the name kept from its purple)
const purpleText = ink;
const purpleTint = Color(0xFFE8E7E9);
const green = Color(0xFF20A76B);     // a lossless dot
const good = Color(0xFF1A634E);      // states, each always with a word
const goodTint = Color(0xFFE2F4EC);
const bad = Color(0xFF922E3D);
const badTint = Color(0xFFF8EBEC);
const red = bad;                     // what deletes

/// Every filled rectangle's corner (brand `--radius`): dots, swatches and the round play button stay round.
const corner = 2.0;
const cornered = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(corner)));

/// (label, ink, fill) per quality.
const quality = {
  'lossless': ('Lossless', good, goodTint),
  'hires': ('Hi-res', good, goodTint),
  // grey, not red: a format, not a fault (owner, 2026-10-22; the brand says red); "Compressed", not "Lossy" (owner,
  // 2026-11-30: the quality words of all three apps)
  'lossy': ('Compressed', ink3, sel),
};

/// TeX Gyre Heros for words, bundled (assets/fonts, GUST licence), so Android matches the iPhone.
const font = 'Heros';

/// IBM Plex Mono for labels, formats, times and counts (assets/fonts, OFL).
const mono = 'Plex Mono';

/// The type scale: five sizes for words, and the mono label for numbers and formats. Times and counts use tabular
/// figures so they don't jitter as they change.
abstract final class TextStyles {
  static const large = TextStyle(fontSize: 32, fontWeight: FontWeight.w700, color: ink, letterSpacing: -0.4);
  static const title = TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: ink, letterSpacing: -0.3);
  static const row = TextStyle(fontSize: 15, color: ink);
  static const rowStrong = TextStyle(fontSize: 15, color: ink, fontWeight: FontWeight.w700);
  static const detail = TextStyle(fontSize: 13, color: ink3);
  /// Small mono labels: uppercase is the caller's (units keep their case: "kHz", not "KHZ"), tracking 0.08 em.
  static const caption = TextStyle(fontFamily: mono, fontWeight: FontWeight.w500, fontSize: 11.5, color: ink3,
      letterSpacing: 0.92, fontFeatures: figures);
  /// Formats, times and counts.
  static const label = TextStyle(fontFamily: mono, fontWeight: FontWeight.w500, fontSize: 12, color: ink3,
      fontFeatures: figures);
  static const figures = [FontFeature.tabularFigures()];
}

/// A format with its units, as the brand asks of every number: "FLAC 16/44.1" → "FLAC 16 bit 44.1 kHz", "AAC 256" →
/// "AAC 256 kbps". Anything else is left as it is. A number and its unit are joined by a non-breaking space ([nb]), so
/// "kHz" never wraps alone onto the next line (user re-check N22, 2026-12-01).
String withUnits(String s) => s
    .replaceAllMapped(RegExp(r'\b(\d{1,2})/(\d{2,3}(?:\.\d+)?)\b(?![ \u00A0]kHz)'), (m) => '${m[1]}${nb}bit ${m[2]}${nb}kHz')
    .replaceAllMapped(RegExp(r'\b(AAC|MP3|OGG|OPUS|M4A|WMA) (\d{2,3})\b(?![ \u00A0]kbps)'), (m) => '${m[1]} ${m[2]}${nb}kbps');

/// A non-breaking space: between a number and its unit.
const nb = '\u00A0';

/// Light only: no dark mode on the phone (owner, 2026-11-30, after trying the build: "Get rid of dark mode on the
/// phone"; Settings › Appearance was built earlier that day, and tried and taken out on 2026-11-02 before that).
ThemeData theme() => ThemeData(
      useMaterial3: true,
      fontFamily: font,
      // one touch everywhere: a press fills the row with the selected-row colour at once, with no ink spreading from
      // the finger (Android's ripple)
      splashFactory: NoSplash.splashFactory,
      highlightColor: sel,
      scaffoldBackgroundColor: scr,
      // every surface paper, with no tint: menus, sheets and dialogs match the screens
      // monochrome, and charcoal for primary: a tonal scheme from the seed gave Material's own parts (the cursor, a
      // switch, a progress bar) a blue
      colorScheme: ColorScheme.fromSeed(seedColor: ink, dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
          primary: ink, onPrimary: scr, secondary: ink, onSecondary: scr, tertiary: ink, onTertiary: scr,
          error: bad, onError: scr, surface: scr, onSurface: ink, surfaceTint: Colors.transparent,
          surfaceContainerLowest: scr, surfaceContainerLow: scr, surfaceContainer: scr, surfaceContainerHigh: scr,
          surfaceContainerHighest: scr),
      bottomSheetTheme: BottomSheetThemeData(backgroundColor: scr, modalBackgroundColor: scr,
          surfaceTintColor: Colors.transparent, shape: cornered),
      popupMenuTheme: PopupMenuThemeData(color: scr, surfaceTintColor: Colors.transparent),
      dialogTheme: DialogThemeData(backgroundColor: scr, surfaceTintColor: Colors.transparent, shape: cornered),
      // one back arrow everywhere (audit 2026-12-03, P2-2): every BackButton, the bars' own included, draws flacmn's
      actionIconTheme: ActionIconThemeData(backButtonIconBuilder: (context) => const BackGlyph()),
      appBarTheme: const AppBarTheme(backgroundColor: scr, foregroundColor: ink, elevation: 0, scrolledUnderElevation: 0),
      // a note (Undo, Added to …) floats in charcoal clear of the playing bar, as iOS shows one
      snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: ink, elevation: 0,
          contentTextStyle: TextStyle(fontFamily: font, fontSize: 15, color: scr),
          actionTextColor: scr, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(corner)),
          insetPadding: const EdgeInsets.fromLTRB(12, 0, 12, 96)),
      filledButtonTheme: const FilledButtonThemeData(style: ButtonStyle(shape: WidgetStatePropertyAll(cornered))),
      outlinedButtonTheme: const OutlinedButtonThemeData(style: ButtonStyle(shape: WidgetStatePropertyAll(cornered))),
      textButtonTheme: const TextButtonThemeData(style: ButtonStyle(shape: WidgetStatePropertyAll(cornered))),
      dividerTheme: DividerThemeData(color: line, space: 1, thickness: 1),
      textSelectionTheme: const TextSelectionThemeData(cursorColor: ink, selectionColor: sel, selectionHandleColor: ink),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: ink, linearTrackColor: line, circularTrackColor: line),
      sliderTheme: SliderThemeData(activeTrackColor: ink, inactiveTrackColor: line, thumbColor: ink,
          trackHeight: 2, overlayShape: RoundSliderOverlayShape(overlayRadius: 14)),
    );

String fmtTime(double s) {
  final t = s < 0 ? 0 : s.floor();
  return '${t ~/ 60}:${(t % 60).toString().padLeft(2, '0')}';
}

Color hexColour(String hex) => Color(int.parse('FF${hex.substring(1)}', radix: 16));
