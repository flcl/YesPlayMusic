import 'dart:convert';
import 'dart:io';

import '../music/models.dart';

const appleNewReleasesSource = 'apple-music-catalog';
final _appleNew = Uri.https('music.apple.com', '/cn/new');

enum AppleReleaseSection {
  recent('6845811579'),
  weekly('6845811469'),
  rnb('6657994055', '/cn/curator/apple-music-r-b/1019400044'),
  jazz('6846228130', '/cn/curator/apple-music-jazz/1019399549'),
  upcoming('6845811730');

  const AppleReleaseSection(this.room, [this.curator]);
  final String room;
  final String? curator;
  Uri get fallback => Uri.https('music.apple.com', '/cn/room/$room');
  Uri get indexUrl =>
      curator == null ? _appleNew : Uri.https('music.apple.com', curator!);
  Set<String> get titles => switch (this) {
    recent => const {'新近发布', '最新发行'},
    weekly => const {'本周新发行'},
    rnb => const {'最新发行', '新近发布'},
    jazz => const {'新歌精选', 'Best New Songs'},
    upcoming => const {'即将发布'},
  };
}

final appleNewReleasesFallback = AppleReleaseSection.recent.fallback;

class AppleNewReleases {
  const AppleNewReleases(this.url, this.albums, [this.nextOffset]);
  final Uri url;
  final List<Album> albums;
  final int? nextOffset;

  bool get more => nextOffset != null;

  AppleNewReleases append(AppleNewReleases page) {
    final seen = albums.map((album) => album.id).toSet();
    return AppleNewReleases(
      url,
      List.unmodifiable([
        ...albums,
        for (final album in page.albums)
          if (seen.add(album.id)) album,
      ]),
      page.nextOffset,
    );
  }
}

typedef AppleReleaseCatalog = Future<Object?> Function(
  String room,
  int offset,
  bool jazz,
);

Map<String, dynamic> _object(Object? value) =>
    value is Map<String, dynamic> ? value : const {};
List<dynamic> _list(Object? value) => value is List ? value : const [];
String _text(Object? value) => value is String ? value : '';

Iterable<Map<String, dynamic>> _pages(String html) sync* {
  final script = RegExp(
    r'<script\b[^>]*\bid="serialized-server-data"[^>]*>([\s\S]*?)</script>',
  ).firstMatch(html)?.group(1);
  if (script == null) return;
  final root = _object(jsonDecode(script));
  for (final page in _list(root['data'])) {
    yield _object(_object(page)['data']);
  }
}

final _numeric = RegExp(r'^\d+$');
final _roomPath = RegExp(r'^/cn/room/\d+$');

Uri? _officialRoom(Object? url) {
  final u = Uri.tryParse(_text(url));
  if (u == null ||
      u.scheme != 'https' ||
      u.authority != 'music.apple.com' ||
      !_roomPath.hasMatch(u.path)) {
    return null;
  }
  return Uri.https('music.apple.com', u.path);
}

Uri? findAppleNewReleasesRoom(
  String html, [
  AppleReleaseSection tab = AppleReleaseSection.recent,
]) {
  for (final page in _pages(html)) {
    for (final block in _list(page['sections'])) {
      final section = _object(block);
      final header = _object(_object(section['header'])['item']);
      final link = _object(header['titleLink']);
      if (tab.titles.contains(_text(link['title']).trim())) {
        final url = _officialRoom(link['url']);
        if (url != null) return url;
      }
    }
  }
  return null;
}

/// Only carry the offset to the catalog bridge. Never follow an arbitrary
/// URL from a response or repeat a cursor.
int? _nextOffset(Object? raw, String room, int current) {
  final path = Uri.tryParse(_text(raw));
  if (path == null ||
      path.hasScheme ||
      path.hasAuthority ||
      path.path != '/v1/editorial/cn/rooms/$room/contents') {
    return null;
  }
  final n = int.tryParse(path.queryParameters['offset'] ?? '');
  return n != null && n > current && n <= 9999 ? n : null;
}

String _artwork(String template) {
  final url = template
      .replaceAll('{w}', '480')
      .replaceAll('{h}', '480')
      .replaceAll('{c}', 'bb')
      .replaceAll('{f}', 'jpg');
  final parsed = Uri.tryParse(url);
  if (parsed == null ||
      parsed.scheme != 'https' ||
      !parsed.host.endsWith('.mzstatic.com') ||
      parsed.userInfo.isNotEmpty ||
      parsed.hasPort) {
    return '';
  }
  return url;
}

AppleNewReleases parseAppleNewReleases(String html, Uri room) {
  final ids = <String>{};
  final albums = <Album>[];
  int? offset;
  final roomId = room.pathSegments.last;
  for (final page in _pages(html)) {
    final next = _object(page['nextIntent']);
    offset ??= _nextOffset(next['url'], roomId, 0);
    for (final block in _list(page['sections'])) {
      final section = _object(block);
      if (!_text(section['id']).endsWith(' - $roomId')) continue;
      for (final raw in _list(section['items'])) {
        final item = _object(raw);
        final descriptor = _object(item['contentDescriptor']);
        if (descriptor['kind'] != 'album') continue;
        final id = _text(_object(descriptor['identifiers'])['storeAdamID']);
        final titles = _list(item['titleLinks']);
        final name = titles.isEmpty
            ? ''
            : _text(_object(titles.first)['title']);
        if (name.isEmpty || !_numeric.hasMatch(id) || !ids.add(id)) continue;
        albums.add(
          Album(
            id: 'cn:$id',
            name: name,
            imageUrl: _artwork(
              _text(_object(_object(item['artwork'])['dictionary'])['url']),
            ),
            artists: [
              for (final artist in _list(item['subtitleLinks']))
                if (_text(_object(artist)['title']).isNotEmpty)
                  Artist(id: '', name: _text(_object(artist)['title'])),
            ],
          ),
        );
      }
    }
  }
  if (albums.isEmpty) throw const FormatException('No release albums');
  return AppleNewReleases(room, List.unmodifiable(albums), offset);
}

AppleNewReleases parseAppleReleaseCatalog(Object? body, Uri room, int offset) {
  final root = _object(body);
  if (root['data'] is! List) {
    throw const FormatException('Invalid editorial page');
  }
  final ids = <String>{};
  final albums = <Album>[];
  for (final row in _list(root['data'])) {
    final item = _object(row);
    if (item['type'] != 'albums') continue;
    final id = _text(item['id']);
    final a = _object(item['attributes']);
    final title = _text(a['name']);
    if (title.isEmpty || !_numeric.hasMatch(id) || !ids.add(id)) continue;
    final artist = _text(a['artistName']);
    albums.add(
      Album(
        id: 'cn:$id',
        name: title,
        imageUrl: _artwork(_text(_object(a['artwork'])['url'])),
        artists: [if (artist.isNotEmpty) Artist(id: '', name: artist)],
        released: _text(a['releaseDate']),
        trackCount: a['trackCount'] is int ? a['trackCount'] as int : 0,
      ),
    );
  }
  return AppleNewReleases(
    room,
    List.unmodifiable(albums),
    _nextOffset(root['next'], room.pathSegments.last, offset),
  );
}

Future<AppleNewReleases> loadAppleReleaseCatalog(
  AppleReleaseCatalog catalog,
  AppleReleaseSection tab,
  Uri room,
  int offset,
) async {
  if (_officialRoom(room.toString()) == null || offset < 0 || offset > 9999) {
    throw const FormatException('Invalid editorial page');
  }
  return parseAppleReleaseCatalog(
    await catalog(
      room.pathSegments.last,
      offset,
      tab == AppleReleaseSection.jazz,
    ),
    room,
    offset,
  );
}

Future<AppleNewReleases> loadAppleNewReleases({
  AppleReleaseSection tab = AppleReleaseSection.recent,
  AppleReleaseCatalog? catalog,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  try {
    Future<String> get(Uri url) async {
      final request = await client.getUrl(url);
      // Public curator aliases may redirect to the canonical localized slug.
      // Dart's GET redirect sends no credentials; the room is still checked.
      request.followRedirects = true;
      request.maxRedirects = 2;
      request.headers.set(HttpHeaders.acceptHeader, 'text/html');
      request.headers.set(HttpHeaders.acceptLanguageHeader, 'zh-CN');
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
        'AppleWebKit/605.1.15 Version/18.0 Safari/605.1.15',
      );
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'Apple Music HTTP ${response.statusCode}',
          uri: url,
        );
      }
      var received = 0;
      return response
          .map((chunk) {
            received += chunk.length;
            if (received > 6 * 1024 * 1024) {
              throw const FormatException('Apple Music page too large');
            }
            return chunk;
          })
          .transform(utf8.decoder)
          .join();
    }

    var room = tab.fallback;
    try {
      final html = await get(tab.indexUrl).timeout(const Duration(seconds: 8));
      room = findAppleNewReleasesRoom(html, tab) ?? room;
    } catch (_) {
      // The last verified mainland room remains usable if the index is down.
    }
    if (tab == AppleReleaseSection.jazz) {
      if (catalog == null) {
        throw const FormatException('Catalog bridge missing');
      }
      return await loadAppleReleaseCatalog(catalog, tab, room, 0);
    }
    try {
      final html = await get(room).timeout(const Duration(seconds: 12));
      return parseAppleNewReleases(html, room);
    } catch (_) {
      if (catalog == null) rethrow;
      return await loadAppleReleaseCatalog(catalog, tab, room, 0);
    }
  } finally {
    client.close(force: true);
  }
}
