import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/plugin/apple_album_favorites.dart';
import 'package:yesplaymusic/plugin/manifest.dart';
import 'package:yesplaymusic/plugin/runtime.dart';

void main() {
  test('companion runs inside the existing Apple plugin module context', () async {
    final dir = Directory.systemTemp.createTempSync('ypm_apple_favorites_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final files = {
      'index.mjs': 'export const existing = () => 7;',
      'catalog.mjs': 'export const parseCatalogId = () => null;',
      'library.mjs': 'export const findLibraryId = () => null;',
      'pagination.mjs': 'export const allPages = async (get, path) => (await get(path)).data;',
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
    expect(await runtime.load(), containsAll(['existing', appleFavoriteStatusOp, appleFavoriteListOp]));
    expect(await runtime.call('existing'), 7);
    expect(await runtime.call(appleFavoriteStatusOp, {'id': 'l.alpha'}), isTrue);
    expect(await runtime.call(appleFavoriteListOp, {'ids': ['l.alpha']}), ['l.alpha']);
    expect(File(p.join(dir.path, appleFavoriteModule)).existsSync(), isFalse);
  });
}
