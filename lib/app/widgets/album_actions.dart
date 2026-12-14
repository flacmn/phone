part of '../screens.dart';

/// An album's sheet (Play Next, Add to Queue, Add to Playlist, the artist), from a press and hold on its card or cover.
void _albumActions(BuildContext context, Collection c, Album a) =>
    _songActions(context, c, [for (final t in a.tracks) t.path], a.title, album: a);

/// A screen reader's actions on an album in a list: Play Next and Add to Queue, each said once done.
Map<CustomSemanticsAction, VoidCallback> _albumSemantics(BuildContext context, Collection c, Album a) {
  final paths = [for (final t in a.tracks) t.path];
  return {
    const CustomSemanticsAction(label: 'Play Next'): () => _queued(context, c, paths, next: true),
    const CustomSemanticsAction(label: 'Add to Queue'): () => _queued(context, c, paths, next: false),
  };
}

/// Play Next or Add to Queue from a sheet or a screen reader's action, said in a note, as Add to Playlist says
/// "Added to …" (otherwise the sheet closes and nothing shows, so people queue an album twice). Playing on
/// the Deck, the songs it hasn't got are left out, and the note says how many.
Future<void> _queued(BuildContext context, Collection c, List<String> paths, {required bool next}) async {
  final n = paths.where((x) => c.entry(x) != null).length;
  final missing = next ? await c.playNext(paths) : await c.addToQueue(paths);
  if (!context.mounted) return;
  final done = next ? 'Playing Next' : 'Added to Queue';
  _note(
    context,
    missing == 0
        ? done
        : missing >= n
        ? 'Not on ${_deckName(c)}'
        : '$done · ${_notOnDeck(c, missing)}',
  );
}

/// "3 songs aren't on Deck".
String _notOnDeck(Collection c, int n) =>
    n == 1 ? '1 song isn\'t on ${_deckName(c)}' : '$n songs aren\'t on ${_deckName(c)}';
