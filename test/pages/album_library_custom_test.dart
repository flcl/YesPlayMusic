import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/data.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/music/source.dart';
import 'package:yesplaymusic/state.dart';

import 'pages_smoke_test.dart' show prepareEnv;

class _StreamingSource extends Source {
  @override
  m.SourceInfo get info =>
      const m.SourceInfo(id: 'test-stream', name: 'Test stream');
  @override
  Set<String> get ops => const {Op.savedAlbums, Op.saveAlbum};

  final writes = <(String, bool)>[];
  bool failWrite = false;

  @override
  Future<List<m.Album>> savedAlbums({int offset = 0}) async => offset == 0
      ? const [m.Album(id: '1', name: 'Album', added: '2026-12-10')]
      : const [];

  @override
  Future<void> saveAlbum(String id, bool saved) async {
    writes.add((id, saved));
    if (failWrite) throw StateError('Simulated write failure');
  }
}

class _AppleMusicSource extends _StreamingSource {
  @override
  m.SourceInfo get info => const m.SourceInfo(
    id: 'apple-music-catalog',
    name: 'Apple Music fixture',
  );
  @override
  Set<String> get ops => const {Op.library, Op.saveAlbum};

  @override
  Future<m.SearchResult> library(m.SearchKind kind, {int offset = 0}) async =>
      kind == m.SearchKind.albums && offset == 0
          ? const m.SearchResult(albums: [
              m.Album(id: 'l.album', name: 'Library album'),
            ])
          : const m.SearchResult();
}

void main() {
  setUpAll(prepareEnv);

  test('sorts by addition date, preserving ties and putting unknown last', () {
    Album album(String id, {DateTime? added, int year = 0}) => Album(
      id: id, title: id, artist: '', cover: '', year: year, spine: 42,
      added: added,
    );
    final albums = [
      album('unknown', year: 2026),
      album('older', added: DateTime(2020), year: 2025),
      album('newer', added: DateTime(2026), year: 2000),
      album('tied', added: DateTime(2026), year: 1999),
    ];
    expect(sortedLibraryAlbums(albums, LibraryAlbumSort.added).map((a) => a.id),
      ['newer', 'tied', 'older', 'unknown']);
    expect(sortedLibraryAlbums(albums, LibraryAlbumSort.released).first.id,
      'unknown');
    expect(albums.first.id, 'unknown');
  });

  test('keeps surviving Apple albums in place across shuffled snapshots', () {
    Album album(String id, [int? year]) => Album(
      id: id,
      title: id,
      artist: '',
      cover: '',
      year: 0,
      spine: 42,
      added: year == null ? null : DateTime(year),
    );
    final first = [album('a', 2024), album('deleted', 2024),
      album('c', 2024), album('u1'), album('u2')];
    final ranks = {for (final (i, item) in first.indexed) item.id: i};
    final fresh = [
      album('u2'), album('c', 2024), album('a', 2024), album('u1'),
      album('new', 2025),
    ];
    expect(
      sortedLibraryAlbums(fresh, LibraryAlbumSort.added, addedTieOrder: ranks)
          .map((a) => a.id),
      ['new', 'a', 'c', 'u1', 'u2'],
    );
  });

  test('remember album order and recover from an unknown preference', () {
    final app = AppState();
    addTearDown(app.dispose);
    app.setAlbumSort(LibraryAlbumSort.added);
    final reopened = AppState();
    addTearDown(reopened.dispose);
    expect(reopened.albumSort, LibraryAlbumSort.added);
    expect(LibraryAlbumSort.fromPreference('unknown'), LibraryAlbumSort.released);
  });

  test('saved library membership wins over missing detail flag', () async {
    final app = AppState();
    addTearDown(app.dispose);
    final source = _StreamingSource();
    app.sources.add(source);
    app.setSource(source.id);
    final lib = app.library!;
    for (var i = 0; i < 30 && lib.albums.isEmpty; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    final album = lib.albums.single;
    app.putAlbum(source.id, const m.AlbumPage(
      album: m.Album(id: '1', name: 'Album'),
      tracks: [],
    ));
    expect(app.isAlbumSaved(album), isTrue);
    expect(source.writes, isEmpty);
    source.failWrite = true;
    await app.toggleSaveAlbum(album);
    expect(source.writes, [('1', false)]);
    expect(app.isAlbumSaved(album), isTrue);
    source.failWrite = false;
    await app.toggleSaveAlbum(album);
    expect(app.isAlbumSaved(album), isFalse);
    expect(lib.albums, isEmpty);
  });

  test('Apple Music full library supplies saved status even without details',
      () async {
    final app = AppState();
    addTearDown(app.dispose);
    final source = _AppleMusicSource();
    app.sources.add(source);
    app.setSource(source.id);
    final lib = app.library!;
    for (var i = 0; i < 30 && lib.albums.isEmpty; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    final album = lib.albums.single;
    expect(app.isAlbumSaved(album), isTrue);
    app.putAlbum(source.id, const m.AlbumPage(
      album: m.Album(id: 'l.album', name: 'Library album', saved: false),
      tracks: [],
    ));
    expect(app.isAlbumSaved(album), isTrue);
    expect(source.writes, isEmpty);

    source.failWrite = true;
    await app.toggleSaveAlbum(album);
    expect(app.isAlbumSaved(album), isTrue);
    source.failWrite = false;
    await app.toggleSaveAlbum(album);
    expect(source.writes, [('l.album', false), ('l.album', false)]);
    expect(app.isAlbumSaved(album), isFalse);
    expect(lib.albums, isEmpty);
  });
}
