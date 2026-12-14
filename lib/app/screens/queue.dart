part of '../screens.dart';

class UpNext extends StatelessWidget {
  const UpNext({super.key, required this.c});
  final Collection c;

  @override
  // on a wash of the playing album's colour, as Now playing is, the songs in its ink
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      // on paper: no album colour but on the album's own page
      const Color? w = null;
      const Color? on = null;
      return _Page(
        c: c,
        title: 'Queue',
        bar: false,
        wash: w,
        actions: [
          TextButton(
            onPressed: () async {
              final gone = await c.clearUpNext();
              if (gone.isNotEmpty && context.mounted) _undo(context, 'Cleared the queue', () => c.addToQueue(gone));
            },
            child: Text('Clear', style: TextStyle(color: on ?? ink)),
          ),
        ],
        body: ListenableBuilder(
          listenable: c,
          builder: (context, _) {
            final next = c.upNext;
            return SafeArea(
              bottom: false,
              child: Column(
                children: [
                  if (c.nowPath != null) _Playing(c: c, path: c.nowPath!, ink: on),
                  _Modes(c: c), // shuffle, repeat and the sleep timer
                  _Heading('Next', ink: on),
                  Expanded(
                    child: next.isEmpty
                        ? const _Empty(text: 'Nothing next')
                        : ReorderableListView.builder(
                            itemCount: next.length,
                            proxyDecorator: (child, i, _) => _lifted(c, next[i], child, wash: w),
                            onReorderItem: c.moveUpNext,
                            itemBuilder: (_, i) => _Swipe(
                              background: w == null ? scr : Colors.transparent,
                              key: ValueKey(('up', c.engine.index, i, next[i])),
                              onRemove: () async {
                                final gone = await c.removeUpNext(i);
                                if (context.mounted) {
                                  _undo(context, 'Removed from the queue', () => c.insertUpNext(gone));
                                }
                              },
                              child: _SongRow(
                                c: c,
                                path: next[i],
                                ink: on,
                                onTap: () => c.skipTo(c.engine.index + 1 + i),
                              ),
                            ),
                          ),
                  ),
                ],
              ),
            );
          },
        ),
      );
    },
  );
}
