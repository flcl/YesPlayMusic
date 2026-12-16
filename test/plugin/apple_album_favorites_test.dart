import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/plugin/apple_album_favorites.dart';
import 'package:yesplaymusic/plugin/manifest.dart';
import 'package:yesplaymusic/plugin/runtime.dart';

void main() {
  test(
    'companion runs inside the existing Apple plugin module context',
    () async {
      final dir = Directory.systemTemp.createTempSync('ypm_apple_favorites_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final files = {
        'index.mjs': 'export const existing = () => 7;',
        'catalog.mjs': 'export const parseCatalogId = () => null;',
        'library.mjs': 'export const findLibraryId = () => null;',
        'pagination.mjs': 'export const allPages = async (get, path) => (await get(path)).data;',
        'apple-api.mjs': r"""
export const requestApple = async (url, options) => {
  if (!url.startsWith("https://amp-api.music.apple.com/v1/editorial/cn/") || options.userToken) throw Error("Not a public editorial request");
  return {
    data: [
      {id:"101", type:"songs", attributes:{url:"https://music.apple.com/cn/album/example/301?i=101"}},
      {id:"102", type:"songs", attributes:{url:"https://music.apple.com/cn/album/example/301?i=102"}},
      {id:"103", type:"songs", attributes:{url:"https://music.apple.com/cn/album/302?i=103"}},
      {id:"104", type:"songs", attributes:{url:"https://elsewhere.example/cn/album/999?i=104"}},
    ],
    next: "/v1/editorial/cn/rooms/123/contents?offset=200",
  };
};
export const publicCatalog = async path => {
  if (!path.endsWith("ids=301,302")) throw Error("Wrong album ids");
  return {data:[{id:"302",type:"albums"},{id:"301",type:"albums"}]};
};
""",
        'account.mjs': """
export const error = (code, message) => Object.assign(Error(message), { code });
export const personalClient = () => ({
  get: async () => ({ data: [{
    id: 'l.alpha', type: 'library-albums', attributes: { inFavorites: true },
  }] }),
});
""",
      };
      for (final entry in files.entries) {
        File(p.join(dir.path, entry.key)).writeAsStringSync(entry.value);
      }
      final runtime = PluginRuntime(
        manifest: PluginManifest.parse('''
        {
          "id":"apple-music-catalog","name":"Apple Music","version":"0.6.0",
          "repository":"https://github.com/Seeridia/ypm-plugin-apple-music",
          "main":"index.mjs"
        }
      '''),
        dir: dir.path,
        dataDir: p.join(dir.path, 'data'),
        settings: const {},
      );
      addTearDown(runtime.dispose);
      expect(
        await runtime.load(),
        containsAll(['existing', appleFavoriteStatusOp, appleFavoriteListOp]),
      );
      expect(await runtime.call('existing'), 7);
      expect(
        await runtime.call(appleFavoriteStatusOp, {'id': 'l.alpha'}),
        isTrue,
      );
      expect(
        await runtime.call(appleFavoriteListOp, {
          'ids': ['l.alpha'],
        }),
        ['l.alpha'],
      );
      final jazz = await runtime.call('customAppleEditorialReleasePage', {
        'room': '123',
        'offset': 100,
        'jazz': true,
      }) as Map;
      expect((jazz['data'] as List).map((a) => a['id']), ['301', '302']);
      expect(jazz['next'], endsWith('offset=200'));
      await expectLater(
        runtime.call('customAppleEditorialReleasePage', {
          'room': 'abc/../../bad',
          'offset': 0,
        }),
        throwsA(anything),
      );
      expect(File(p.join(dir.path, appleFavoriteModule)).existsSync(), isFalse);
    },
  );
}
