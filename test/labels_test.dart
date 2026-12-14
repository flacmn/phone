// Source labels and quality checks from desktop flacmn and flacmn deck (lib/library/labels.dart), and Connections
// from the listening matrix (lib/library/connections.dart).
import 'dart:convert';
import 'dart:io';

import 'package:flacmn/library/connections.dart';
import 'package:flacmn/library/labels.dart';
import 'package:flacmn/sync/receive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('labels', () {
    test('an album with neither has no label', () {
      expect(AlbumLabel.fromOffer({'id': 'a'}), isNull);
      expect(shownQuality('hires', null), (q: 'hires', word: 'Hi-res', note: '', source: ''));
    });

    test('the source stands beside the word; real hi-res has no "verified" note', () {
      final l = AlbumLabel.fromOffer({
        'origin': {'source': 'vinyl', 'label': 'Vinyl', 'how': 'recorded with flacmn', 'date': 'YYYY-MM-DD'},
        'verdict': {'verdict': 'lossless', 'hires': true, 'detail': 'genuine hi-res: full spectrum'},
      })!;
      expect(shownQuality('hires', l), (q: 'hires', word: 'Hi-res', note: '', source: 'Vinyl'));
      final checked = AlbumLabel.fromOffer({
        'verdict': {'verdict': 'lossless', 'hires': true},
      });
      expect(shownQuality('hires', checked), (q: 'hires', word: 'Hi-res', note: '', source: ''));
    });

    test('the audio wins over the source', () {
      final cd = AlbumLabel.fromOffer({
        'origin': {'source': 'cd', 'label': 'CD'},
        'verdict': {'verdict': 'lossy_source', 'hires': false},
      });
      expect(shownQuality('lossless', cd), (q: 'lossy', word: 'Compressed', note: 'Made from an MP3', source: ''));
      final mp3 = AlbumLabel.fromOffer({
        'verdict': {'verdict': 'lossy_source', 'hires': false, 'cutoff_hz': 16700},
      });
      expect(shownQuality('lossless', mp3).note, 'Made from an MP3: sound stops at 16.7 kHz');
      expect(
        shownQuality(
          'lossy',
          AlbumLabel.fromOffer({
            'origin': {'label': 'CD'},
          }),
        ).word,
        'Compressed',
      );
      final fake = AlbumLabel.fromOffer({
        'verdict': {'verdict': 'upsampled', 'hires': true},
      });
      expect(shownQuality('hires', fake), (q: 'lossless', word: 'Lossless', note: 'Upscaled from a CD', source: ''));
      final padded = AlbumLabel.fromOffer({
        'verdict': {'verdict': 'padded', 'hires': true},
      });
      expect(shownQuality('hires', padded), (
        q: 'lossless',
        word: 'Lossless',
        note: 'Upscaled from 16-bit',
        source: '',
      ));
      // where the sound stops, as desktop and the deck word it (final UX pass F6): a CD measures about 25.6 kHz
      final cdUp = AlbumLabel.fromOffer({
        'verdict': {'verdict': 'upsampled', 'hires': true, 'cutoff_hz': 25641},
      });
      expect(shownQuality('hires', cdUp).note, 'Upscaled from a CD');
      final lower = AlbumLabel.fromOffer({
        'verdict': {'verdict': 'upsampled', 'hires': true, 'cutoff_hz': 27973},
      });
      expect(shownQuality('hires', lower).note, 'Upscaled from a lower resolution: sound stops at 28.0 kHz');
      expect(AlbumLabel.fromOffer(lower!.toOffer())!.cutoffHz, 27973); // kept in .flacmn.json as it came
    });

    test('a colour chosen on the computer comes with the album and stands over the cover\'s', () {
      expect(AlbumLabel.fromOffer({'colour': '#B0563A'})!.colour, '#b0563a');
      expect(AlbumLabel.fromOffer({'colour': 'red'}), isNull); // not a colour: nothing to keep
      final dir = Directory.systemTemp.createTempSync('colour');
      final a = OfferedAlbum.fromJson({'id': 'x', 'dir': 'A/B', 'files': [], 'colour': '#b0563a'});
      Directory(p.join(dir.path, 'A', 'B')).createSync(recursive: true);
      SyncClient.labelled(a, dir.path);
      final album = p.join(dir.path, 'A', 'B');
      albumLabels.reread();
      expect(albumTrace(album, '#1f4f8f'), '#b0563a');
      SyncClient.labelled(
        OfferedAlbum.fromJson({'id': 'x', 'dir': 'A/B', 'files': []}),
        dir.path,
      ); // back to the cover's
      albumLabels.reread();
      expect(albumTrace(album, '#1f4f8f'), '#1f4f8f');
      dir.deleteSync(recursive: true);
    });

    test('a received album keeps its labels in its folder', () {
      final dir = Directory.systemTemp.createTempSync('labels');
      final a = OfferedAlbum.fromJson({
        'id': 'x',
        'dir': 'A/B',
        'files': [],
        'origin': {'source': 'cd', 'label': 'CD', 'how': 'ripped by flacmn'},
      });
      Directory(p.join(dir.path, 'A/B')).createSync(recursive: true);
      SyncClient.labelled(a, dir.path);
      final back = AlbumLabels.read(p.join(dir.path, 'A/B'))!;
      expect((back.label, back.how), ('CD', 'ripped by flacmn'));
      expect(OfferedAlbum.fromJson(jsonDecode(jsonEncode(a.toJson())) as Map).label?.label, 'CD');
      SyncClient.labelled(OfferedAlbum.fromJson({'id': 'x', 'dir': 'A/B', 'files': []}), dir.path);
      expect(File(p.join(dir.path, 'A/B', labelsFile)).existsSync(), isFalse);
      final labels = AlbumLabels()..streamed('/cache/A/B', a.label);
      expect(labels.of('/cache/A/B')?.label, 'CD');
      expect(labels.of(p.join(dir.path, 'A/B')), isNull);
    });
  });

  group('connections', () {
    // three albums of yours and one you don't own: Rubin produced 0 and 1, Kim played on 1 and 2, the label is on all
    List<int> file({Map<String, Object?>? near}) => gzip.encode(
      utf8.encode(
        jsonEncode({
          'v': 1,
          'roles': ['artist', 'producer', 'musician', 'engineer', 'writer', 'label'],
          'albums': {
            'rg': ['r0', 'r1', 'r2', 'r3'],
            'release': ['', '', '', ''],
            'title': ['Björk Songs', 'Second', 'Third', 'Faint'],
            'artist': ['Ann', 'Bo', 'Cy', 'Di'],
            'year': [0, 0, 0, 0],
            'own': [1, 1, 1, 0],
            'pop': [0, 0, 0, 0],
          },
          'people': {
            'mbid': ['p0', 'p1', 'p2', 'p3'],
            'name': ['Rick Rubin', 'Kim', 'Big Label', 'Ann'],
            'kind': [0, 0, 1, 0],
            'n': [2, 3, 100000, 50],
          },
          'credits': {
            'album': [0, 1, 1, 2, 0, 1, 2, 3, 0, 3],
            'person': [0, 0, 1, 1, 2, 2, 2, 2, 3, 3],
            'role': [1, 1, 2, 2, 5, 5, 5, 5, 0, 0],
          },
          'links': {'from': [], 'to': [], 'kind': []},
          'near': ?near,
        }),
      ),
    );

    test('albums are near by the people they share', () {
      final m = Matrix.parse(file())!;
      final i = m.find('ann', 'Bjork songs')!; // as Search folds names
      final near = m.nearby(i);
      expect(near.first.title, 'Second');
      expect(near.first.via.first, (name: 'Rick Rubin', role: 'producer'));
      expect(near.map((n) => n.title), contains('Faint'));
      expect(near.firstWhere((n) => n.title == 'Faint').own, isFalse);
      expect(m.credits(i)['Producer'], ['Rick Rubin']);
      expect(m.find('Di', 'Faint'), isNull); // only your own albums are found
    });

    test('the credit embeddings come first when the file has them', () {
      final m = Matrix.parse(
        file(
          near: {
            'album': [0],
            'to': [2],
            'score': [91],
          },
        ),
      )!;
      expect(m.nearby(0).first.title, 'Third');
    });

    test('a file this app can not read is ignored', () {
      expect(Matrix.parse([1, 2, 3]), isNull);
      expect(Matrix.parse(gzip.encode(utf8.encode('{"v": 2}'))), isNull);
    });
  });
}
