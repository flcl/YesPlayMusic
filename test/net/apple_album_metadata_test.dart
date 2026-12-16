import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/data.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/net/apple_album_metadata.dart';
import 'package:yesplaymusic/pages/album.dart';

void main() {
  test('reads album genre and day, not the similarly named track row', () {
    final metadata = parseAppleAlbumMetadata({
      'results': [
        {
          'wrapperType': 'track',
          'collectionId': 6830512369,
          'primaryGenreName': 'Music',
        },
        {
          'wrapperType': 'collection',
          'collectionType': 'Album',
          'collectionId': 6830512369,
          'collectionName': 'THE JESUS GENERATION',
          'primaryGenreName': '基督教与福音',
          'releaseDate': '2026-12-04T08:00:00Z',
        },
      ],
    }, '6830512369');
    expect(metadata, (genre: '基督教与福音', releaseDay: '2026-12-04'));
    const album = Album(
      id: 'example',
      title: '',
      artist: '',
      cover: '',
      year: 2026,
      spine: 42,
    );
    expect(albumHeaderLabel(album, '专辑', metadata), '专辑 · 2026-12-04 · 基督教与福音');
    expect(albumHeaderLabel(album, '专辑', null), '专辑 · 2026');
  });

  test(
    'uses a library track only when its public lookup matches the album',
    () {
      final lookup = appleAlbumLookup(
        const m.AlbumPage(
          album: m.Album(id: 'l.test', name: 'THE JESUS GENERATION'),
          tracks: [
            m.Track(
              id: '6830512370',
              name: '',
              url: 'https://music.apple.com/cn/song/6830512370',
            ),
          ],
        ),
      )!;
      expect(lookup.track, isTrue);
      expect(lookup.country, 'cn');
      expect(
        appleCollectionForTrack({
          'results': [
            {
              'wrapperType': 'track',
              'trackId': 6830512370,
              'collectionName': 'Unrelated',
              'collectionId': 8,
            },
            {
              'wrapperType': 'track',
              'trackId': 6830512370,
              'collectionName': 'THE JESUS GENERATION',
              'collectionId': 6830512369,
            },
          ],
        }, lookup),
        '6830512369',
      );
    },
  );

  test('uses a verified matching track album ID without a track request', () {
    const same = m.Track(
      id: '42',
      name: 'Song',
      album: m.Album(id: 'cn:987', name: ' THE  JESUS GENERATION '),
    );
    const other = m.Track(
      id: '43',
      name: 'Song',
      album: m.Album(id: 'cn:432', name: 'Different album'),
    );
    expect(
      appleAlbumLookup(
        const m.AlbumPage(
          album: m.Album(id: 'l.user', name: 'The Jesus Generation'),
          tracks: [other, same, same],
        ),
      ),
      (country: 'cn', id: '987', track: false, albumName: ''),
    );
  });

  test('does not use a non-Apple URL or private identifier for a lookup', () {
    expect(
      appleAlbumLookup(
        const m.AlbumPage(
          album: m.Album(id: 'l.private', name: 'Private'),
          tracks: [
            m.Track(id: '10', name: '', url: 'https://example.org/cn/song/10'),
            m.Track(
              id: 'i.private',
              name: '',
              url: 'https://music.apple.com/cn/song/10',
            ),
          ],
        ),
      ),
      isNull,
    );
  });

  test('preserves a known date without calling the public source', () {
    final album = Album(
      id: 'example',
      title: '',
      artist: '',
      cover: '',
      year: 2026,
      spine: 42,
      released: DateTime(2026, 12, 4),
    );
    expect(
      albumHeaderLabel(album, '专辑', (genre: 'Gospel', releaseDay: '')),
      '专辑 · 2026-12-04 · Gospel',
    );
  });
}
