/// A touch target at least 44 pt (48 dp on Android) each way around something drawn smaller (a link that's one line of text, a slim
/// pill), without changing how it's laid out or looks: the extra is taken from the space around it. It's one node for
/// a screen reader too, as large as the target, so VoiceOver and TalkBack frame it the same way.
///
/// A box only takes touches inside itself, so the extra reaches only as far as the TapArea's parent: put it directly
/// in the Column (or other parent) that holds the space around, or wrap the parents in between in TapAreas of their
/// own with [semantics] off, each passing a touch on to the nearest point inside.
library;

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';

class TapArea extends SingleChildRenderObjectWidget {
  const TapArea({super.key, this.min, this.button = false, this.semantics = true, super.child});
  /// The least each way: by default 44 pt on iOS (Apple's guideline), 48 dp on Android (Google's)
  final double? min;
  final bool button;            // read out as a button (a link that opens a screen)
  final bool semantics;         // one node for a screen reader, as large as the target

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTapArea(_min(context), button, semantics);

  double _min(BuildContext context) => min ?? switch (Theme.of(context).platform) {
        TargetPlatform.iOS || TargetPlatform.macOS => 44,
        _ => 48,
      };

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) => (renderObject as _RenderTapArea)
    ..min = _min(context)
    ..button = button
    ..semantics = semantics;
}

class _RenderTapArea extends RenderProxyBox {
  _RenderTapArea(this._min, this._button, this._semantics);
  double _min;
  bool _button, _semantics;

  set semantics(bool v) {
    if (v == _semantics) return;
    _semantics = v;
    markNeedsSemanticsUpdate();
  }

  set min(double v) {
    if (v == _min) return;
    _min = v;
    markNeedsSemanticsUpdate();
  }

  set button(bool v) {
    if (v == _button) return;
    _button = v;
    markNeedsSemanticsUpdate();
  }

  Rect get _area {
    final dx = math.max(0.0, (_min - size.width) / 2), dy = math.max(0.0, (_min - size.height) / 2);
    return Rect.fromLTRB(-dx, -dy, size.width + dx, size.height + dy);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!_area.contains(position) || child == null || size.isEmpty) return false;
    // a touch just outside lands on the nearest point inside, so the child takes it as its own
    final inside = Offset(position.dx.clamp(0.0, size.width - 0.01), position.dy.clamp(0.0, size.height - 0.01));
    if (!child!.hitTest(result, position: inside)) return false;
    result.add(BoxHitTestEntry(this, position));
    return true;
  }

  @override
  Rect get semanticBounds => _semantics ? _area : super.semanticBounds;

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    if (!_semantics) return;
    config
      ..isSemanticBoundary = true
      ..isMergingSemanticsOfDescendants = true;
    if (_button) config.isButton = true;
  }
}
