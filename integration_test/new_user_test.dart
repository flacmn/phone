// ignore_for_file: avoid_print
// A new user's first hour, on a simulator against the real engine: their music copied in (FLAC, hi-res, MP3, ALAC,
// AAC, Ogg, Opus, WAV, AIFF, a folder of damaged files), then every operation through the screens: Albums, an
// album, Artists, Search (with and without accents, and nothing found), swipes to queue and play next, Up Next
// (remove, Undo, Clear), Now playing (play, pause, next, previous), Playlists (new, add from a song's sheet, rename,
// delete, Undo), Settings (Read the library again, Storage, Licences), and Home's line for what can't play.
//   flutter test integration_test/new_user_test.dart -d <simulator> --dart-define=FLACMN_MUSIC=<folder>
// FLACMN_MUSIC is a folder on this Mac holding the music to copy in (the simulator reads the Mac's files); without
// it the test is skipped. The test uninstalls the app when it ends.

import 'dart:io';

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;

const music = String.fromEnvironment('FLACMN_MUSIC');

void copyTree(Directory from, Directory to) {
  for (final e in from.listSync(recursive: true, followLinks: false)) {
    final rel = p.relative(e.path, from: from.path), dest = p.join(to.path, rel);
    if (e is Directory) Directory(dest).createSync(recursive: true);
    if (e is File) {
      Directory(p.dirname(dest)).createSync(recursive: true);
      e.copySync(dest);
    }
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a new user, every operation', (tester) async {
    final c = Collection();
    await tester.pumpWidget(FlacmnApp(c: c));
    await c.start();

    Future<void> settle([int ms = 600]) async {
      for (var t = 0; t < ms; t += 50) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> waitFor(bool Function() ok, String what, {int seconds = 15}) async {
      final end = DateTime.now().add(Duration(seconds: seconds));
      while (!ok()) {
        if (DateTime.now().isAfter(end)) fail('timed out waiting for $what');
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> tapText(String text, {bool last = false}) async {
      final f = find.text(text);
      expect(f, findsWidgets, reason: 'no "$text" on screen');
      await tester.ensureVisible(last ? f.last : f.first);
      await tester.tap(last ? f.last : f.first, warnIfMissed: false);
      await settle();
    }

    Future<void> back() async {
      await tester.pageBack();
      await settle();
    }

    void step(String s) => print('FLACMN step: $s');

    // ---- first launch: nothing yet, the three ways in -----------------------------------------------------------
    step('first launch');
    await settle(1500);
    expect(find.text('Add your music'), findsOneWidget);
    expect(find.text('Receive from computer'), findsOneWidget);
    if (music.isEmpty) {
      print('FLACMN: FLACMN_MUSIC not set, the rest skipped');
      return;
    }

    // ---- music copied in, as from the Finder; pulled to refresh ---------------------------------------------------
    step('copy music in and refresh');
    copyTree(Directory(music), Directory(c.docs));
    // and one album as Receive from computer leaves it, for Storage
    copyTree(Directory(p.join(music, 'Maya', 'Fleetwood Mac', 'Rumours')),
        Directory(p.join(c.docs, 'From flacmn', 'Fleetwood Mac', 'Rumours (received)')));
    await c.refresh();
    await settle(1500);
    final titles = {for (final a in c.library.albums) a.title};
    print('FLACMN albums: ${titles.length}: $titles');
    expect(titles, containsAll(['Homogenic', 'Currents', 'Rumours', 'Sling']));
    expect(titles.contains('Broken Stuff'), isFalse, reason: 'damaged files are left out');
    expect(c.library.unplayable, isNotEmpty);
    expect(find.textContaining("can't play here"), findsOneWidget);
    await tester.tap(find.textContaining("can't play here"));
    await settle();
    expect(find.text("Can't play here"), findsOneWidget);
    await tapText('OK');

    // ---- Albums and an album --------------------------------------------------------------------------------------
    step('albums');
    await tapText('Albums');
    expect(find.text('Homogenic'), findsWidgets);
    await tapText('Homogenic');
    expect(find.textContaining('24 bit 96 kHz'), findsWidgets);
    expect(find.text('Play'), findsOneWidget);

    // ---- Now playing: play, pause, next, previous -------------------------------------------------------------------
    step('play an album');
    await tapText('Play');
    await waitFor(() => c.engine.playing && c.engine.position > 0.3, 'playback');
    expect(c.engine.fileRate, 96000);
    await c.next();
    await waitFor(() => c.engine.index == 1, 'the next song');
    await c.previous();
    await waitFor(() => c.engine.index == 0, 'back to the first song');
    await c.toggle();
    await waitFor(() => !c.engine.playing, 'pause');
    expect(c.engine.error, isNull);
    await back();                              // the album
    await back();                              // Albums
    await back();                              // Home

    // ---- Artists ---------------------------------------------------------------------------------------------------
    step('artists');
    await tapText('Artists');
    expect(find.text('Björk'), findsWidgets);
    await tapText('Björk');
    expect(find.text('Homogenic'), findsWidgets);
    await back();
    await back();

    // ---- Search: accents folded, partial words, nothing found --------------------------------------------------------
    step('search');
    await tapText('Search');
    final field = find.byType(TextField);
    await tester.enterText(field, 'bjork');
    await settle();
    expect(find.text('Björk'), findsWidgets, reason: '"bjork" finds Björk');
    await tester.enterText(field, '音楽');
    await settle();
    expect(find.text('音楽図鑑'), findsWidgets);
    await tester.enterText(field, 'zzzz nothing');
    await settle();
    expect(find.text('Nothing found'), findsOneWidget);
    await back();

    // ---- swipes: right queues an album, left plays it next ----------------------------------------------------------
    step('swipes');
    final rumours = c.library.albums.indexWhere((a) => a.title == 'Rumours');
    await c.playAlbum(rumours);
    await waitFor(() => c.engine.playing, 'Rumours to play');
    await tapText('Albums');
    final w = tester.getSize(find.byType(MaterialApp)).width;
    Future<void> swipe(String title, double dx) async {
      // the list builds only the rows in view: scroll to the album first
      await tester.scrollUntilVisible(find.text(title), 300, scrollable: find.byType(Scrollable).first, maxScrolls: 60);
      await settle();
      final f = find.text(title).first;
      final at = tester.getCenter(f) + Offset(w * 0.1 - tester.getCenter(f).dx + w * 0.3, 0);
      final g = await tester.startGesture(at);
      for (var i = 0; i < 12; i++) {
        await g.moveBy(Offset(dx / 12, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await settle();
    }

    final before = c.upNext.length;
    await swipe('Currents', w * 0.6);          // right: Add to Queue
    expect(c.upNext.length, greaterThan(before), reason: 'a right swipe queues the album');
    final queued = c.upNext.length;
    await swipe('Sling', -w * 0.6);            // left: Play Next
    expect(c.upNext.length, greaterThan(queued), reason: 'a left swipe plays the album next');
    expect(c.entry(c.upNext.first)?.album.title, 'Sling', reason: 'Play Next goes first');
    await back();

    // ---- Up Next: remove a song, Undo, Clear, Undo -----------------------------------------------------------------
    step('up next');
    final n = c.upNext.length;
    final removed = await c.removeUpNext(0);
    expect(c.upNext.length, n - 1);
    await c.insertUpNext(removed);          // Undo
    expect(c.upNext.length, n);
    final cleared = await c.clearUpNext();
    expect(c.upNext, isEmpty);
    await c.addToQueue(cleared);               // Undo
    expect(c.upNext.length, n);

    // ---- Playlists: new, add from a song's sheet, rename, delete and Undo -------------------------------------------
    step('playlists');
    final pl = c.newPlaylist('Road trip');
    final homogenic = c.library.albums.firstWhere((a) => a.title == 'Homogenic');
    c.addToPlaylist(pl, [homogenic.tracks.first.path, ...c.library.albums.firstWhere((a) => a.title == 'Currents').tracks.map((t) => t.path)]);
    expect(pl.tracks.length, 4);
    await tapText('Playlists');
    expect(find.text('Road trip'), findsWidgets);
    await tapText('Road trip');
    expect(find.text('Play'), findsOneWidget);
    // press and hold a song, drag it down: the playlist's order changes
    final firstSong = pl.tracks.first;
    final row = find.text(c.entry(firstSong)!.track.title).first;
    final drag = await tester.startGesture(tester.getCenter(row));
    await tester.pump(const Duration(milliseconds: 800));          // the hold that lifts it
    for (var i = 0; i < 20; i++) {
      await drag.moveBy(const Offset(0, 12));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await drag.up();
    await settle();
    expect(pl.tracks.first, isNot(firstSong), reason: 'a dragged song moves');
    expect(pl.tracks, contains(firstSong));
    // its … sheet: Rename, then Delete (asked first), then Undo
    await tester.tap(find.byTooltip('More for Road trip'));
    await settle();
    await tapText('Rename');
    await tester.enterText(find.byType(EditableText).last, 'Summer 🚗 / mix');
    await settle();
    await tapText('Save');
    expect(pl.name, 'Summer 🚗 / mix');
    await tester.tap(find.byTooltip('More for Summer 🚗 / mix'));
    await settle();
    await tapText('Delete playlist');
    expect(find.text('Delete Summer 🚗 / mix?'), findsOneWidget);
    await tapText('Delete', last: true);
    expect(c.playlists.contains(pl), isFalse);
    await tapText('Undo');
    expect(c.playlists.contains(pl), isTrue, reason: 'Undo brings the playlist back');
    await back();

    // ---- Settings: Read the library again, Storage, Licences ---------------------------------------------------------
    step('settings');
    await tapText('Settings');
    expect(find.text('On My iPhone'), findsOneWidget);
    await tapText('Read the library again');
    await waitFor(() => c.scanning == null, 'the library read again', seconds: 30);
    await tapText('Storage');
    expect(find.text('Rumours'), findsWidgets, reason: 'the received album is listed');
    final received = Directory(p.join(c.docs, 'From flacmn', 'Fleetwood Mac', 'Rumours (received)'));
    expect(received.existsSync(), isTrue);
    await tapText('Remove');
    expect(find.textContaining('Remove Rumours'), findsOneWidget, reason: 'it asks first');
    await tapText('Remove', last: true);
    await waitFor(() => !received.existsSync(), 'the received copy to go');
    expect(find.textContaining('Nothing received'), findsOneWidget);
    await back();
    await tapText('Licences');
    await settle(1500);
    expect(find.textContaining('flacmn'), findsWidgets);
    await back();
    await back();

    await c.audio.pause();
    step('done');
  }, timeout: const Timeout(Duration(minutes: 6)));
}
