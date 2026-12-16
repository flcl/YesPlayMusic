import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/net/apple_new_releases.dart';

String page(Map<String, Object?> data) =>
    '<script type="application/json" id="serialized-server-data">'
    '${jsonEncode({
      'data': [
        {'data': data},
      ],
    })}</script>';

Map<String, Object?> shelf(String id, String title, String href) => {
  'id': 'square-lockup-swoosh - $id',
  'header': {
    'item': {
      'titleLink': {'title': title, 'url': href},
    },
  },
};

Map<String, Object?> album(
  String id,
  String title, {
  String kind = 'album',
}) => {
  'contentDescriptor': {
    'kind': kind,
    'identifiers': {'storeAdamID': id},
  },
  'titleLinks': [
    {'title': title},
  ],
  'subtitleLinks': [
    {'title': '艺人'},
  ],
  'artwork': {
    'dictionary': {'url': 'https://is1-ssl.mzstatic.com/cover/{w}x{h}{c}.{f}'},
  },
};

void main() {
  test(
    'locates the current mainland room, not the weekly or foreign shelves',
    () {
      final html = page({
        'sections': [
          shelf('1', '本周新发行', 'https://music.apple.com/cn/room/1'),
          shelf('2', '新近发布', 'https://music.apple.com/jp/room/2'),
          shelf('3', '新近发布', 'https://music.apple.com/cn/room/3'),
        ],
      });
      expect(findAppleNewReleasesRoom(html)?.path, '/cn/room/3');
    },
  );

  test('retains editorial order, dedupes and scopes album links to cn', () {
    final html = page({
      'sections': [
        {
          ...shelf('2', '', ''),
          'items': [album('1', '别区')],
        },
        {
          ...shelf('3', '', ''),
          'items': [
            album('8', '专辑八'),
            album('8', '重复'),
            album('4', '专辑四'),
            album('5', '单曲资源', kind: 'song'),
            album('x', '坏 ID'),
          ],
        },
      ],
      'nextIntent': {'url': '/v1/editorial/cn/rooms/3/contents?offset=100'},
    });
    final result = parseAppleNewReleases(
      html,
      Uri.parse('https://music.apple.com/cn/room/3'),
    );
    expect(result.albums.map((x) => x.id), ['cn:8', 'cn:4']);
    expect(result.albums.first.name, '专辑八');
    expect(result.albums.first.artists.first.name, '艺人');
    expect(result.albums.first.imageUrl, endsWith('480x480bb.jpg'));
    expect(result.more, isTrue);
  });

  test('rejects an empty or changed upstream response', () {
    expect(
      () => parseAppleNewReleases('<html></html>', appleNewReleasesFallback),
      throwsFormatException,
    );
  });
  test('discovers weekly and upcoming independently of the recent room', () {
    final html = page({
      'sections': [
        shelf('3', '新近发布', 'https://music.apple.com/cn/room/3'),
        shelf('4', '本周新发行', 'https://music.apple.com/cn/room/4'),
        shelf('5', '即将发布', 'https://music.apple.com/cn/room/5'),
      ],
    });
    expect(
      findAppleNewReleasesRoom(html, AppleReleaseSection.weekly)?.path,
      '/cn/room/4',
    );
    expect(
      findAppleNewReleasesRoom(html, AppleReleaseSection.upcoming)?.path,
      '/cn/room/5',
    );
  });

  test(
    'catalog continuation only accepts a forward cursor for the same room',
    () {
      final room = Uri.parse('https://music.apple.com/cn/room/3');
      final data = [
        {
          'id': '8',
          'type': 'albums',
          'attributes': {'name': 'First', 'artistName': 'Artist'},
        },
        {
          'id': '8',
          'type': 'albums',
          'attributes': {'name': 'Duplicate'},
        },
        {
          'id': '5',
          'type': 'songs',
          'attributes': {'name': 'Song'},
        },
      ];
      const next = '/v1/editorial/cn/rooms/3/contents?offset=200';
      final result = parseAppleReleaseCatalog(
        {'data': data, 'next': next},
        room,
        100,
      );
      expect(result.nextOffset, 200);
      expect(result.albums.single.id, 'cn:8');
      expect(result.albums.single.artists.single.name, 'Artist');
      expect(result.append(result).albums, hasLength(1));
      for (final invalid in [
        '/v1/editorial/cn/rooms/3/contents?offset=100',
        '/v1/editorial/cn/rooms/4/contents?offset=200',
        'https://music.apple.com$next',
        '//not-apple.example$next',
      ]) {
        expect(
          parseAppleReleaseCatalog(
            {'data': data, 'next': invalid},
            room,
            100,
          ).nextOffset,
          isNull,
        );
      }
    },
  );
}
