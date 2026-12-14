part of '../screens.dart';

/// A press that shows over its child (a cover included: an InkWell's fill sits under it), the ink at 12 %, for the
/// covers on Home's shelf, Artists' and Playlists' shelves and Most played.
class _Press extends StatefulWidget {
  const _Press({required this.child, required this.onTap, this.onLongPress});
  final Widget child;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  State<_Press> createState() => _PressState();
}

class _PressState extends State<_Press> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTapDown: (_) => _set(true),
    onTapUp: (_) => _set(false),
    onTapCancel: () => _set(false),
    onTap: widget.onTap,
    onLongPress: widget.onLongPress == null
        ? null
        : () {
            _set(false);
            HapticFeedback.mediumImpact();
            widget.onLongPress!();
          },
    child: DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(color: _down ? _inkIn(context).withValues(alpha: 0.12) : Colors.transparent),
      child: widget.child,
    ),
  );
}
