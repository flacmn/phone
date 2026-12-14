/// A page of two parts, one at its own height and the other filling what's left, that scrolls rather than overflows
/// when there isn't room for both (a phone sideways, a small phone at a large text size). When both fit it lays out
/// exactly as a Column with the filling part in an Expanded, so nothing moves on an ordinary screen.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

enum _Slot { fixed, fill }

/// [fill] above or below [fixed] (by [fillFirst]), given the height left over, or [minFill] when there's less than
/// that, the whole scrolling if it's then taller than the screen.
class FillOrScroll extends StatelessWidget {
  const FillOrScroll({super.key, required this.fixed, required this.fill, this.fillFirst = false, this.minFill = 0});
  final Widget fixed, fill;
  final bool fillFirst;
  final double minFill;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => SingleChildScrollView(
      child: _Fill(viewport: box.maxHeight, minFill: minFill, fillFirst: fillFirst, fixed: fixed, fill: fill),
    ),
  );
}

class _Fill extends SlottedMultiChildRenderObjectWidget<_Slot, RenderBox> {
  const _Fill({
    required this.viewport,
    required this.minFill,
    required this.fillFirst,
    required this.fixed,
    required this.fill,
  });
  final double viewport, minFill;
  final bool fillFirst;
  final Widget fixed, fill;

  @override
  Iterable<_Slot> get slots => _Slot.values;

  @override
  Widget? childForSlot(_Slot slot) => slot == _Slot.fixed ? fixed : fill;

  @override
  _RenderFill createRenderObject(BuildContext context) => _RenderFill(viewport, minFill, fillFirst);

  @override
  void updateRenderObject(BuildContext context, _RenderFill renderObject) => renderObject
    ..viewport = viewport
    ..minFill = minFill
    ..fillFirst = fillFirst;
}

class _RenderFill extends RenderBox with SlottedContainerRenderObjectMixin<_Slot, RenderBox> {
  _RenderFill(this._viewport, this._minFill, this._fillFirst);

  double _viewport, _minFill;
  bool _fillFirst;
  set viewport(double v) {
    if (v != _viewport) {
      _viewport = v;
      markNeedsLayout();
    }
  }

  set minFill(double v) {
    if (v != _minFill) {
      _minFill = v;
      markNeedsLayout();
    }
  }

  set fillFirst(bool v) {
    if (v != _fillFirst) {
      _fillFirst = v;
      markNeedsLayout();
    }
  }

  RenderBox? get _fixed => childForSlot(_Slot.fixed);
  RenderBox? get _fill => childForSlot(_Slot.fill);

  @override
  void performLayout() {
    final w = constraints.maxWidth, fixed = _fixed!, fill = _fill!;
    fixed.layout(BoxConstraints(minWidth: w, maxWidth: w), parentUsesSize: true);
    final room = _viewport.isFinite ? _viewport - fixed.size.height : _minFill;
    final h = math.max(room, _minFill);
    fill.layout(BoxConstraints.tightFor(width: w, height: h));
    (fill.parentData! as BoxParentData).offset = _fillFirst ? Offset.zero : Offset(0, fixed.size.height);
    (fixed.parentData! as BoxParentData).offset = _fillFirst ? Offset(0, h) : Offset.zero;
    size = constraints.constrain(Size(w, h + fixed.size.height));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in children) {
      context.paintChild(child, offset + (child.parentData! as BoxParentData).offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in children) {
      final at = (child.parentData! as BoxParentData).offset;
      if (result.addWithPaintOffset(
        offset: at,
        position: position,
        hitTest: (r, p) => child.hitTest(r, position: p),
      )) {
        return true;
      }
    }
    return false;
  }

  @override
  double computeMinIntrinsicHeight(double width) => 0;
  @override
  double computeMaxIntrinsicHeight(double width) => 0;
  @override
  double computeMinIntrinsicWidth(double height) => 0;
  @override
  double computeMaxIntrinsicWidth(double height) => 0;
}
