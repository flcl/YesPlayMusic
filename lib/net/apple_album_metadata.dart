import 'dart:convert';
import 'dart:io';

import '../music/models.dart';

typedef AppleAlbumMetadata = ({String genre, String releaseDay});
typedef AppleAlbumLookup = ({
  String country,
  String id,
  bool track,
  String albumName,
});

final _catalogId = RegExp(r'^([a-z]{2}):(\d+)$');
final _digits = RegExp(r'^\d+$');
final _country = RegExp(r'^[a-z]{2}$');
final _day = RegExp(r'^\d{4}-\d{2}-\d{2}(?:T|$)');

/// Use only public Apple catalog identifiers already returned by the source.
AppleAlbumLookup? appleAlbumLookup(AlbumPage album) {
  final catalog = _catalogId.firstMatch(album.album.id);
  if (catalog != null) {
    return (
      country: catalog.group(1)!,
      id: catalog.group(2)!,
      track: false,
      albumName: '',
    );
  }
  if (album.album.name.trim().isEmpty) return null;
  for (final track in album.tracks) {
    final url = Uri.tryParse(track.url);
    if (url == null ||
        url.scheme != 'https' ||
        url.authority != 'music.apple.com' ||
        url.pathSegments.length < 3) {
      continue;
    }
    final country = url.pathSegments.first;
    final id = track.id;
    if (!_country.hasMatch(country) || !_digits.hasMatch(id)) continue;
    return (country: country, id: id, track: true, albumName: album.album.name);
  }
  return null;
}

Iterable<Map<String, dynamic>> _rows(Object? body) {
  final results = body is Map ? body['results'] : null;
  return results is List ? results.whereType<Map<String, dynamic>>() : const [];
}

String _normalized(Object? value) =>
    value is String ? value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ') : '';

/// A track can occur on several releases. Verify the album name before
/// accepting its collection id; read the genre and date from the album row.
String? appleCollectionForTrack(Object? body, AppleAlbumLookup key) {
  for (final row in _rows(body)) {
    if (row['wrapperType'] != 'track' || '${row['trackId']}' != key.id ||
        _normalized(row['collectionName']) != _normalized(key.albumName)) {
      continue;
    }
    final id = '${row['collectionId']}';
    if (_digits.hasMatch(id)) return id;
  }
  return null;
}

AppleAlbumMetadata? parseAppleAlbumMetadata(Object? body, String id) {
  for (final row in _rows(body)) {
    if (row['wrapperType'] != 'collection' ||
        row['collectionType'] != 'Album' || '${row['collectionId']}' != id) {
      continue;
    }
    final g = row['primaryGenreName'];
    final date = row['releaseDate'];
    final genre = g is String ? g.trim() : '';
    final releaseDay = date is String && _day.hasMatch(date)
        ? date.substring(0, 10)
        : '';
    return genre.isEmpty && releaseDay.isEmpty
        ? null
        : (genre: genre, releaseDay: releaseDay);
  }
  return null;
}

final _memo = <AppleAlbumLookup, ({DateTime at, Future<AppleAlbumMetadata?> value})>{};

Future<AppleAlbumMetadata?> appleAlbumMetadata(AppleAlbumLookup key) {
  final now = DateTime.now();
  final old = _memo.remove(key);
  if (old != null && now.difference(old.at) < const Duration(minutes: 10)) {
    _memo[key] = old;
    return old.value;
  }
  final value = _load(key);
  _memo[key] = (at: now, value: value);
  if (_memo.length > 128) _memo.remove(_memo.keys.first);
  return value;
}

Future<AppleAlbumMetadata?> _load(AppleAlbumLookup key) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
  try {
    Future<Object?> get(String id) async {
      final request = await client.getUrl(
        Uri.https('itunes.apple.com', '/lookup', {'id': id, 'country': key.country}),
      );
      request.followRedirects = false;
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) return null;
      var size = 0;
      final body = await response.map((bytes) {
        size += bytes.length;
        if (size > 512 * 1024) throw const FormatException('Lookup too large');
        return bytes;
      }).transform(utf8.decoder).join();
      return jsonDecode(body);
    }

    Future<AppleAlbumMetadata?> resolve() async {
      final id = key.track ? appleCollectionForTrack(await get(key.id), key) : key.id;
      return id == null ? null : parseAppleAlbumMetadata(await get(id), id);
    }

    return await resolve().timeout(const Duration(seconds: 8));
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}
