import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/pages/album_favorite_button.dart';
import 'package:yesplaymusic/state.dart';

import 'pages_smoke_test.dart' show appFor, prepareEnv;

class _FavoriteApp extends AppState {
  final accepted = Completer<void>();
  final synced = Completer<bool?>();
  final actions = <bool>[];

  @override
  bool? cachedAlbumFavorite(String id) => false;

  @override
  Future<bool> readAlbumFavorite(String id) async => false;

  @override
  Future<({Future<bool?> confirmation})> writeAlbumFavorite(
    String id,
    bool on,
  ) async {
    actions.add(on);
    await accepted.future;
    return (confirmation: synced.future);
  }
}

void main() {
  setUpAll(prepareEnv);

  testWidgets('responds immediately while Apple accepts and syncs the star',
      (tester) async {
    final app = _FavoriteApp();
    addTearDown(app.dispose);
    await tester.pumpWidget(appFor(
      app,
      child: AlbumFavoriteButton(app: app, albumId: '@apple-music-catalog/l.a'),
    ));
    await tester.pumpAndSettle();
    expect(find.text('☆'), findsOneWidget);
    await tester.tap(find.text('☆'));
    await tester.pump();
    expect(find.text('★'), findsOneWidget);
    expect(app.actions, [true]);
    app.accepted.complete();
    await tester.pump();
    expect(find.text('★'), findsOneWidget);
    app.synced.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('★'), findsOneWidget);
  });

  testWidgets('missing read-back does not display a confirmed star',
      (tester) async {
    final app = _FavoriteApp();
    addTearDown(app.dispose);
    await tester.pumpWidget(appFor(
      app,
      child: AlbumFavoriteButton(app: app, albumId: '@apple-music-catalog/l.a'),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('☆'));
    await tester.pump();
    app.accepted.complete();
    app.synced.complete(null);
    await tester.pumpAndSettle();
    expect(find.text('☆'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
