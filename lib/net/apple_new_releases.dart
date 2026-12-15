import 'dart:convert';
import 'dart:io';

import '../music/models.dart';

const appleNewReleasesSource = 'apple-music-catalog';
final _appleNew = Uri.https('music.apple.com', '/cn/new');
final appleNewReleasesFallback = Uri.https(
  'music.apple.com',
  '/cn/room/6845811579',
);

typedef AppleNewReleases = ({Uri url, List<Album> albums, bool more});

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

Uri? _officialRoom(Object? url) {
  final u = Uri.tryParse(_text(url));
  if (u == null ||
      u.scheme != 'https' ||
      u.authority != 'music.apple.com' ||
      !RegExp(r'^/cn/room/\d+$').hasMatch(u.path)) {
    return null;
  }
  return u.removeFragment();
}

Uri? findAppleNewReleasesRoom(String html) {
  for (final page in _pages(html)) {
    for (final block in _list(page['sections'])) {
      final section = _object(block);
      final header = _object(_object(section['header'])['item']);
      final link = _object(header['titleLink']);
      final title = _text(link['title']).trim();
      if (title == '新近发布' || title == '最新发行') {
        final url = _officialRoom(link['url']);
        if (url != null) return url;
      }
    }
  }
  return null;
}

String _artwork(Map<String, dynamic> item) {
  final artwork = _object(_object(item['artwork'])['dictionary']);
  final url = _text(artwork['url'])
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
  var more = false;
  final roomId = room.pathSegments.last;
  for (final page in _pages(html)) {
    final next = _object(page['nextIntent']);
    more =
        more ||
        _text(next['url'])
            .startsWith('/v1/editorial/cn/rooms/$roomId/contents?');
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
        if (name.isEmpty || !RegExp(r'^\d+$').hasMatch(id) || !ids.add(id)) {
          continue;
        }
        albums.add(
          Album(
            id: 'cn:$id',
            name: name,
            imageUrl: _artwork(item),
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
  return (url: room, albums: List.unmodifiable(albums), more: more);
}

Future<AppleNewReleases> loadAppleNewReleases() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  try {
    Future<String> get(Uri url) async {
      final request = await client.getUrl(url);
      request.followRedirects = false;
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

    var room = appleNewReleasesFallback;
    try {
      final html = await get(_appleNew).timeout(const Duration(seconds: 8));
      room = findAppleNewReleasesRoom(html) ?? room;
    } catch (_) {
      // If only the index is unavailable, still try the last verified room.
    }
    final html = await get(room).timeout(const Duration(seconds: 12));
    return parseAppleNewReleases(html, room);
  } finally {
    client.close(force: true);
  }
}
