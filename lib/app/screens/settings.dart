part of '../screens.dart';

/// Settings, as an iOS grouped list: the folders read (with how many albums each holds); Connections, the computers
/// and flacmn decks (Devices, Storage); Streaming quality, the most a
/// song from a player is fetched at; the library read again; Licences and Version.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.c});
  final Collection c;

  @override
  // on the wash Home is on; its groups stay light cards, their captions in the wash's ink
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      return _Page(
        c: c,
        title: 'Settings',
        wash: _washColour(c),
        body: ListenableBuilder(
          listenable: c,
          builder: (context, _) {
            int albumsIn(String f) => c.library.albums.where((a) => p.isWithin(f, a.dir)).length;
            String count(int n) => '$n album${n == 1 ? '' : 's'}';
            final players = [...?c.streamer?.players];
            final names = {for (final k in pairedDevices(c)) shownName(k.name)};
            final pad = MediaQuery.paddingOf(context); // on a wash the bar is see-through, the list under it
            return ListView(
              padding: EdgeInsets.fromLTRB(16, 8 + pad.top, 16, 24 + pad.bottom),
              children: [
                const _GroupCaption('Music folders'),
                _Group(
                  children: [
                    for (final (i, f) in c.folders.indexed)
                      _Cell(
                        icon: Glyph.folder,
                        iconColour: purple,
                        title: i == 0 ? (_apple(context) ? 'On My iPhone' : 'On this phone') : f.split('/').last,
                        // what it holds and that albums are removed there ("Storage" was hard to find)
                        subtitle: i == 0 ? _onPhoneLine(c) : count(albumsIn(f)),
                        // the app's own folder: what's in it, Storage folded in, and Files from there
                        chevron: i == 0,
                        onTap: i == 0 ? () => _open(context, StorageScreen(c: c)) : null,
                        trailing: i == 0
                            ? null
                            : TextButton(
                                style: TextButton.styleFrom(
                                  foregroundColor: _WashInk.of(context) ?? red,
                                  minimumSize: const Size(44, 44),
                                ),
                                // its albums leave at once, with Undo; the folder is forgotten once the note goes (one tap
                                // would otherwise take a whole library out, and getting it back means Files)
                                onPressed: () async {
                                  final name = f.split('/').last;
                                  await c.leaveFolder(f);
                                  if (!context.mounted) return c.forgetFolder(f);
                                  final how = await _undo(context, 'Removed $name', () => c.keepFolder(f));
                                  if (how != SnackBarClosedReason.action) await c.forgetFolder(f);
                                },
                                child: Text(
                                  'Remove',
                                  semanticsLabel: 'Remove ${f.split('/').last}',
                                  style: const TextStyle(fontSize: 15, fontFamily: font),
                                ),
                              ),
                      ),
                    _Cell(
                      icon: Glyph.add,
                      iconColour: purple,
                      title: 'Add a folder',
                      titleColour: purple,
                      onTap: c.scanning == null ? c.addFolder : null,
                    ),
                    // says what it found ("No new albums found" or the number of
                    // new albums found), on its line and in a note
                    _Cell(
                      icon: Glyph.refresh,
                      title: 'Read the library again',
                      subtitle: c.scanning != null
                          ? c.status
                          : c.foundNew != null
                          ? foundWords(c.foundNew!)
                          : c.status?.replaceAll(' · Why?', '') ?? 'Finds added and removed albums',
                      trailing: c.scanning == null ? null : MnDots(width: 24, colour: _WashInk.of(context) ?? ink),
                      onTap: c.scanning == null
                          ? () async {
                              final n = await c.readAgain();
                              if (context.mounted) _note(context, foundWords(n));
                            }
                          : null,
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                // ReplayGain from the songs' tags, as desktop flacmn's Even loudness writes them (gain.dart)
                const _GroupCaption('Loudness'),
                _Group(
                  children: [
                    for (final m in GainMode.values)
                      _Cell(
                        title: m.label,
                        subtitle: m.detail,
                        trailing: c.gainMode == m ? SpcIcon(Glyph.check, color: _WashInk.of(context) ?? ink) : null,
                        onTap: () => c.setGainMode(m),
                        selected: c.gainMode == m,
                      ),
                  ],
                ),
                const _GroupFooter('From ReplayGain tags. Songs without them play as they are.'),
                const SizedBox(height: 24),
                // DEVICES, not CONNECTIONS: that's the credits on an album's page and the desktop's tab
                const _GroupCaption('Devices'),
                // one row for all of them, the machines by their own names ("Sam's MacBook Air", "Sam's flacmn deck pro")
                _Group(
                  children: [
                    _Cell(
                      icon: Glyph.network,
                      title: 'Devices',
                      subtitle: names.isEmpty ? 'None paired' : names.join(', '),
                      chevron: true,
                      onTap: () => _open(context, DevicesScreen(c: c)),
                    ),
                  ],
                ),
                if (players.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  const _GroupCaption('Streaming quality'),
                  _Group(
                    children: [
                      for (final q in StreamQuality.values)
                        _Cell(
                          title: q.label,
                          subtitle: q.detail,
                          trailing: c.streamer?.quality == q
                              ? SpcIcon(Glyph.check, color: _WashInk.of(context) ?? ink)
                              : null,
                          onTap: () => c.setStreamQuality(q),
                          selected: c.streamer?.quality == q,
                        ),
                    ],
                  ),
                  _GroupFooter('Streamed songs at most. Songs on this ${_device(context)} play as they are.'),
                  const SizedBox(height: 24),
                  const _GroupCaption('Streaming cache'),
                  _Group(
                    children: [
                      for (final gb in Streamer.caps)
                        _Cell(
                          title: '$gb GB',
                          trailing: c.streamer?.capGB == gb
                              ? SpcIcon(Glyph.check, color: _WashInk.of(context) ?? ink)
                              : null,
                          onTap: () => c.setStreamCache(gb),
                          selected: c.streamer?.capGB == gb,
                        ),
                    ],
                  ),
                  _GroupFooter('Streamed songs kept, oldest out first. At home the queue is fetched ahead.'),
                ],

                // the categories made on the computer (desktop's Settings › Custom tags), off until switched on here
                //
                const SizedBox(height: 24),
                const _GroupCaption('Custom tags'),
                _Group(
                  children: [
                    // one node for the row, read as a switch: the switch's own node had no words (ux_audit_test)
                    Semantics(
                      toggled: c.customTagsOn,
                      child: _Cell(
                        title: 'Show in Albums',
                        subtitle: c.customTags.isEmpty
                            ? 'None made on the computer yet'
                            : c.customTags.map((t) => t.name).join(', '),
                        trailing: ExcludeSemantics(
                          child: Switch.adaptive(
                            value: c.customTagsOn,
                            activeTrackColor: _WashInk.of(context) ?? ink,
                            onChanged: c.setCustomTagsOn,
                          ),
                        ),
                        onTap: () => c.setCustomTagsOn(!c.customTagsOn),
                      ),
                    ),
                  ],
                ),
                const _GroupFooter('Made in flacmn on your computer: Settings › Custom tags.'),
                const SizedBox(height: 24),
                const _GroupCaption('About'),
                ..._about(context, c),
              ],
            );
          },
        ),
      );
    },
  );
}

/// Settings' About group: Licences, Version and the trademark line.
List<Widget> _about(BuildContext context, Collection c) => [
  _Group(
    children: [
      _Cell(
        icon: Glyph.document,
        title: 'Licences',
        chevron: true,
        onTap: () => _open(context, LicencesScreen(c: c)),
      ),
      _Cell(
        icon: Glyph.info,
        title: 'Version',
        trailing: Text(
          appVersion.split('+').first, // 1.0.0, not the build's +1
          style: TextStyles.detail.copyWith(color: _soft(context, _WashInk.of(context))),
        ),
      ),
    ],
  ),
  const _GroupFooter(
    'flacmn™ and the mn mark are trademarks of specmn studio. Open code under the Apache '
    'License 2.0.',
  ),
];

/// What Read the library again found: "No new albums found", "1 new album found", "3 new albums found".
String foundWords(int n) => n == 0
    ? 'No new albums found'
    : n == 1
    ? '1 new album found'
    : '$n new albums found';

/// The app's own folder in the phone's file browser (iOS: Files, On My iPhone › flacmn), or where to find it.
Future<void> _openOwnFolder(BuildContext context, Collection c, String folder) async {
  if (await c.audio.openFolder(folder) || !context.mounted) return;
  await _tell(
    context,
    _ownFolder(context),
    _apple(context) ? 'Files › On My iPhone › flacmn' : 'File manager › ${_ownFolder(context)}',
  );
}
