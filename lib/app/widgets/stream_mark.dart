part of '../screens.dart';

/// "flacmn stream": the wordmark, then the word, the word's baseline on the foot of the wordmark's letters (the SVG's
/// box runs a little below them, 6.4 % of its height). Laid out as tall as the wordmark's letters, from the top of its
/// "f" to their foot, so whatever centres it (Download beside it on an album's page, a row's tag in Albums) centres
/// what's seen.
class StreamMark extends StatelessWidget {
  const StreamMark({super.key, required this.colour, this.height = 13, this.word = 'stream', this.wordStyle});
  final Color colour;
  final double height; // the wordmark's box
  final String word;
  final TextStyle? wordStyle; // the word's own face and size (a list's line), else the words' face to match height

  // where the letters sit in assets/flacmn-charcoal.svg's 7.196-high box: the top of the "f" and the letters' foot
  static const _top = 0.538 / 7.196, _foot = 6.736 / 7.196;

  @override
  Widget build(BuildContext context) => _InkBox(
    height: height * (_foot - _top),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        _SetBaseline(
          baseline: height * _foot,
          child: createCompatVectorGraphic(
            loader: const AssetBytesLoader('assets/flacmn-charcoal.svg'),
            height: height,
            colorFilter: ColorFilter.mode(colour, BlendMode.srcIn),
          ),
        ),
        SizedBox(width: height * 0.3),
        Text(
          word,
          style: wordStyle ?? TextStyle(fontSize: height * 15 / 13, color: colour, height: 1),
        ),
      ],
    ),
  );
}

/// Its child as it is, with its baseline at [baseline] from its top (a picture has none of its own, and [Baseline]
/// would put the picture's bottom on it).
class _SetBaseline extends SingleChildRenderObjectWidget {
  const _SetBaseline({required this.baseline, super.child});
  final double baseline;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSetBaseline(baseline);

  @override
  void updateRenderObject(BuildContext context, _RenderSetBaseline renderObject) => renderObject.baseline = baseline;
}

class _RenderSetBaseline extends RenderProxyBox {
  _RenderSetBaseline(this._baseline);
  double _baseline;
  set baseline(double v) {
    if (v == _baseline) return;
    _baseline = v;
    markNeedsLayout();
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) => _baseline;
}

/// Its child laid out freely and drawn with its baseline at [height], taking [height] (the ink above the baseline)
/// as its own: the room under the baseline, which "stream" doesn't use, isn't counted.
class _InkBox extends SingleChildRenderObjectWidget {
  const _InkBox({required this.height, super.child});
  final double height;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderInkBox(height);

  @override
  void updateRenderObject(BuildContext context, _RenderInkBox renderObject) => renderObject.height = height;
}

class _RenderInkBox extends RenderShiftedBox {
  _RenderInkBox(this._height) : super(null);
  double _height;
  set height(double v) {
    if (v == _height) return;
    _height = v;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final c = child!..layout(constraints.loosen(), parentUsesSize: true);
    final base = c.getDistanceToBaseline(TextBaseline.alphabetic) ?? c.size.height;
    (c.parentData! as BoxParentData).offset = Offset(0, _height - base);
    size = constraints.constrain(Size(c.size.width, _height));
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) => _height;
}
