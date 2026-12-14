part of '../screens.dart';

/// The albums received from computers (From flacmn), the space each takes, and Remove from phone: the one place the
/// app deletes music, and only its own received copies (the computer is told, so it doesn't send them again).
class StorageScreen extends StatelessWidget {
  const StorageScreen({super.key, required this.c});
  final Collection c;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // the wash follows the album playing, as Home's
    listenable: c,
    builder: (context, _) => _Page(
      c: c,
      title: _apple(context) ? 'On My iPhone' : 'On this phone',
      wash: _washColour(c),
      clear: true,
      body: Builder(
        builder: (context) {
          final into = c.receiver.into;
          final got = [
            for (final a in c.library.albums)
              if (c.docs.isNotEmpty && p.isWithin(into, a.dir)) a,
          ]..sort((a, b) => b.size.compareTo(a.size));
          final total = got.fold(0, (s, a) => s + a.size);
          final files = _apple(context) ? 'Files' : 'your file manager';
          return ListView(
            children: [
              // the folder itself, in Files, where albums are copied in (was a tap on the row in Settings)
              _Row(
                leading: SpcIcon(Glyph.folder, color: _inkIn(context)),
                title: 'Open in $files',
                wrap: true, // whole at large text
                detail: 'See or copy in albums',
                onTap: c.folders.isEmpty ? null : () => _openOwnFolder(context, c, c.folders.first),
              ),
              const _Heading('Received from a computer'),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Text(
                  got.isEmpty
                      ? 'None. Manage copied-in albums in $files.'
                      : 'Received albums take ${_bytes(total)}. Remove deletes this ${_device(context)}\'s copy only.',
                  style: TextStyle(fontSize: 13, color: _inkIn(context)),
                ),
              ),
              for (final a in got)
                _Row(
                  leading: CoverArt(c: c, album: a, size: 44, semantics: false),
                  wrap: true, // the whole title at any size, Remove under it when large
                  title: a.title,
                  detail: '${a.artist} · ${withUnits(a.fmt)} · ${_bytes(a.size)}',
                  trailing: TextButton(
                    onPressed: () async {
                      final sure = await _confirm(
                        context,
                        'Remove ${a.title} from this ${_device(context)}?',
                        'Send it again from flacmn on your computer to restore it.',
                        'Remove',
                        destructive: true,
                      );
                      if (sure) await c.receiver.removeFromPhone(a.dir);
                    },
                    child: Text('Remove', style: TextStyle(color: _inkIn(context))),
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );
}

/// Settings' On My iPhone line: what the app's own folder holds, and that albums are removed there (Storage,
/// folded in here, couldn't be found).
String _onPhoneLine(Collection c) {
  final mine = c.docs.isEmpty
      ? const <Album>[]
      : [
          for (final a in c.library.albums)
            if (p.isWithin(c.docs, a.dir)) a,
        ];
  final n = mine.length, size = mine.fold(0, (s, a) => s + a.size);
  return ['$n album${n == 1 ? '' : 's'}', if (size > 0) _bytes(size), if (n > 0) 'Remove albums'].join(' · ');
}
