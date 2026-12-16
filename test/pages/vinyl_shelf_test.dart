import 'package:flutter/foundation.dart' show ValueKey;
import 'package:flutter/gestures.dart';
import 'package:flutter/painting.dart' show MatrixUtils;
import 'package:flutter/widgets.dart' show Color, DecoratedBox, ShapeDecoration;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/data.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/pages/vinyl_shelf.dart';
import 'package:yesplaymusic/shell.dart';
import 'package:yesplaymusic/state.dart';
import 'package:yesplaymusic/ui/menu.dart';

import 'pages_smoke_test.dart' show appFor, prepareEnv;

class _VinylLibraryApp extends AppState {
  @override
  final SourceLibrary library = SourceLibrary();
}

class _VinylPlaybackApp extends AppState {
  final played = <(String, bool?)>[];

  @override
  Future<void> playAlbumById(String id, {bool? shuffled}) async {
    played.add((id, shuffled));
  }
}

void main() {
  setUpAll(prepareEnv);

  test('center is flat and flanking covers tilt symmetrically', () {
    final center = vinylPose(0, 320);
    final left = vinylPose(-1, 320);
    final right = vinylPose(1, 320);
    expect(center, (x: 0.0, yaw: 0.0, scale: 1.0));
    expect(left.x, -right.x);
    expect(left.yaw, -right.yaw);
    expect(left.scale, right.scale);
    expect(right.yaw, lessThan(0));
    final matrix = vinylProjection(1, 320);
    final outerTop = MatrixUtils.transformPoint(
      matrix,
      const Offset(160, -160),
    );
    final innerTop = MatrixUtils.transformPoint(
      matrix,
      const Offset(-160, -160),
    );
    expect(outerTop.dy, lessThan(innerTop.dy));
    expect(innerTop.dx - 160, inExclusiveRange(8, 24));
    expect(vinylThickness(320), closeTo(15.36, 0.001));
    expect(vinylPose(0.35, 320).yaw.abs(), lessThan(right.yaw.abs()));
  });

  test('the spine turns exactly 90 degrees about the shared cover seam', () {
    for (final right in [true, false]) {
      final turn = vinylSpineTurn(right);
      const seam = Offset(0, -160);
      expect(MatrixUtils.transformPoint(turn, seam), seam);
      final far = MatrixUtils.transformPoint(
        turn,
        Offset((right ? 1.0 : -1.0) * vinylThickness(320), -160),
      );
      expect(far.dx, closeTo(0, 1e-10));
      expect(far.dy, -160);
      expect(turn.entry(2, 0) * (right ? 1 : -1), -1);
    }
  });

  testWidgets(
    'hover reveals play on only the center cover without navigation',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = _VinylPlaybackApp();
      addTearDown(app.dispose);
      const albums = [
        Album(
          id: 'a',
          title: 'First',
          artist: '',
          cover: '',
          year: 2026,
          spine: 44,
        ),
        Album(
          id: 'b',
          title: 'Next',
          artist: '',
          cover: '',
          year: 2026,
          spine: 44,
        ),
      ];
      await tester.pumpWidget(
        appFor(app, child: const VinylShelf(albums: albums)),
      );
      await tester.pumpAndSettle();
      final cover = find.byKey(const ValueKey('vinyl-cover-a'));
      final button = find.byKey(const ValueKey('vinyl-play-a'));
      expect(button, findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(cover));
      await tester.pumpAndSettle();
      expect(button, findsOneWidget);
      expect(find.byKey(const ValueKey('vinyl-play-b')), findsNothing);
      final center = tester.getRect(cover).center;
      final location = tester.getCenter(button);
      expect(location.dx, greaterThan(center.dx));
      expect(location.dy, greaterThan(center.dy));
      final savedRoute = app.path;
      await mouse.moveTo(location);
      await tester.pumpAndSettle();
      expect(button, findsOneWidget);
      await mouse.down(location);
      await mouse.up();
      await tester.pumpAndSettle();
      expect(app.played, [('a', false)]);
      expect(app.path, savedRoute);
      await mouse.moveTo(const Offset(0, 0));
      await tester.pumpAndSettle();
      expect(button, findsNothing);
      await mouse.removePointer();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('horizontal swipe and arrows move the shared album selection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = AppState();
    addTearDown(app.dispose);

    final albums = [
      for (var i = 0; i < 4; i++)
        Album(
          id: 'album-$i',
          title: 'Album $i',
          artist: 'Artist $i',
          cover: '',
          year: 2026,
          spine: 42 + i.toDouble(),
        ),
    ];
    await tester.pumpWidget(appFor(app, child: VinylShelf(albums: albums)));
    await tester.pumpAndSettle();
    expect(find.text('Artist 0'), findsOneWidget);
    final firstCover = find.byKey(const ValueKey('vinyl-cover-album-0'));
    final caption = find.byKey(const ValueKey('vinyl-caption'));
    final cover = tester.getRect(firstCover);
    expect(cover.width, 520);
    expect(tester.getTopLeft(caption).dy - cover.bottom, 16);
    await tester.tap(
      firstCover,
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(find.text('播放'), findsOneWidget);
    closeMenu();
    await tester.pumpAndSettle();
    final sideCover = find.byKey(const ValueKey('vinyl-cover-album-1'));
    final spine = find.byKey(const ValueKey('vinyl-spine-album-1'));
    expect(
      find.descendant(of: spine, matching: find.text('Artist 1')),
      findsOneWidget,
    );
    for (final item in [sideCover, spine]) {
      // Target the painted position: the stage owns 3-D secondary hits.
      await tester.tapAt(
        tester.getCenter(item),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.text('播放'), findsOneWidget);
      // One artist label on the spine, one in that album's menu header.
      expect(find.text('Artist 1'), findsNWidgets(2));
      closeMenu();
      await tester.pumpAndSettle();
    }
    await tester.timedDrag(
      find.byType(VinylShelf),
      const Offset(-120, 0),
      const Duration(milliseconds: 650),
    );
    await tester.pumpAndSettle();
    expect(app.shelfId, 'album-1');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(app.shelfId, 'album-2');
    expect(find.text('Artist 2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'mouse wheel steps one album with a spring and ignores tiny deltas',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = AppState();
      addTearDown(app.dispose);
      const a = Album(
        id: '0',
        title: 'First',
        artist: 'First Artist',
        cover: '',
        year: 2026,
        spine: 44,
      );
      final albums = [
        a,
        for (var i = 1; i < 5; i++)
          Album(
            id: '$i',
            title: 'Title $i',
            artist: 'Artist $i',
            cover: '',
            year: 2026,
            spine: 44,
          ),
      ];
      await tester.pumpWidget(appFor(app, child: VinylShelf(albums: albums)));
      await tester.pumpAndSettle();
      final firstCover = find.byKey(const ValueKey('vinyl-cover-0'));
      final start = tester.getCenter(firstCover);
      void scroll(Offset delta) => tester.binding.handlePointerEvent(
        PointerScrollEvent(
          kind: PointerDeviceKind.mouse,
          position: start,
          scrollDelta: delta,
        ),
      );
      scroll(const Offset(0, 3));
      await tester.pumpAndSettle();
      expect(tester.getCenter(firstCover), start);
      expect(app.shelfId, isEmpty);
      scroll(const Offset(0, 1200));
      await tester.pump();
      expect(app.shelfId, '1');
      expect(
        tester.getCenter(firstCover),
        start,
      ); // first animation frame, no jump
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.getCenter(firstCover).dx, lessThan(start.dx));
      scroll(const Offset(120, 1));
      scroll(const Offset(0, 120));
      expect(app.shelfId, '3');
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.byKey(const ValueKey('vinyl-cover-3'))).dx,
        start.dx,
      );
    },
  );

  testWidgets(
    'vinyl color fills resized window down through the player and disables only its fade',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = _VinylLibraryApp()
        ..queue = [
          Track.of(
            const m.Track(id: 'fixture', source: 'local', name: 'Track'),
          ),
        ];
      addTearDown(app.dispose);
      app.library.albums = const [
        Album(
          id: '0',
          title: 'Example',
          artist: '',
          cover: '',
          year: 2026,
          spine: 44,
        ),
      ];
      app.go('/library/albums/vinyl');
      await tester.pumpWidget(appFor(app, child: const Shell()));
      await tester.pumpAndSettle();
      final bg = find.byKey(const ValueKey('vinyl-window-color'));
      expect(tester.getRect(bg), const Rect.fromLTWH(0, 0, 1280, 800));
      expect(
        tester.widget<MiniPlayer>(find.byType(MiniPlayer)).fadeBackground,
        isFalse,
      );
      final volume = find.byType(VolumeSeg);
      expect(tester.widget<VolumeSeg>(volume).shadow, isFalse);
      expect(tester.widget<VolumeSeg>(volume).onCover, isFalse);
      expect(tester.widget<VolumeSeg>(volume).fill.a, closeTo(0.13, 0.005));
      Iterable<ShapeDecoration> playerShapes() => tester
          .widgetList<DecoratedBox>(
            find.descendant(
              of: find.byType(MiniPlayer),
              matching: find.byType(DecoratedBox),
            ),
          )
          .map((box) => box.decoration)
          .whereType<ShapeDecoration>();
      final surface = tester.widget<VolumeSeg>(volume).bg;
      expect(surface, const Color.fromRGBO(0, 0, 0, 0.26));
      expect(playerShapes().where((d) => d.color == surface), hasLength(7));
      expect(
        playerShapes().any((d) => d.shadows?.isNotEmpty ?? false),
        isFalse,
      );
      tester.view.physicalSize = const Size(2200, 900);
      await tester.pumpAndSettle();
      expect(tester.getRect(bg), const Rect.fromLTWH(0, 0, 2200, 900));
      app.go('/library/albums');
      await tester.pumpAndSettle();
      expect(find.byType(VinylBackdrop), findsNothing);
      expect(
        tester.widget<MiniPlayer>(find.byType(MiniPlayer)).fadeBackground,
        isTrue,
      );
      expect(tester.widget<VolumeSeg>(volume).shadow, isTrue);
      expect(playerShapes().any((d) => d.shadows?.isNotEmpty ?? false), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'vinyl opens to the recent sleeve, locates current playback, and ignores a missing album',
    (tester) async {
      tester.view.physicalSize = const Size(1040, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = _VinylLibraryApp();
      addTearDown(app.dispose);
      final albums = [
        for (final (id, title, day) in const [
          ('a', 'Alpha', 1),
          ('b', 'Beta', 3),
          ('c', 'Gamma', 2),
        ])
          Album(
            id: id,
            title: title,
            artist: '',
            cover: '',
            year: 2026,
            spine: 44,
            added: DateTime(2026, 4, day),
          ),
      ];
      Track trackAt(String id) => Track.of(
        m.Track(
          id: 'song-$id',
          source: 'local',
          name: 'Song $id',
          album: m.Album(id: id, name: 'Album $id'),
        ),
      );
      app.library.albums = albums.take(2).toList();
      app.library.loading.add('albums');
      app.queue = [trackAt('c'), trackAt('a'), trackAt('deleted')];
      app.go(AppState.vinylLibraryPath);
      await tester.pumpWidget(appFor(app, child: const Shell()));
      await tester.pumpAndSettle();
      final caption = find.byKey(const ValueKey('vinyl-caption'));
      Finder title(String text) =>
          find.descendant(of: caption, matching: find.text(text));
      expect(title('Beta'), findsOneWidget);

      // The recent record arrives on a later page, after initial render.
      app.update(() {
        app.library.albums = albums;
        app.library.loading.remove('albums');
      });
      await tester.pumpAndSettle();
      expect(title('Gamma'), findsOneWidget);
      expect(app.shelfId, 'c');
      final locate = find.byKey(const ValueKey('mini-locate-album'));
      expect(locate, findsOneWidget);

      // Playing something else doesn't move the shelf until asked.
      app.update(() => app.index = 1);
      await tester.pumpAndSettle();
      expect(title('Gamma'), findsOneWidget);
      await tester.tap(locate);
      await tester.pump();
      expect(title('Gamma'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(title('Alpha'), findsOneWidget);

      app.update(() => app.index = 2);
      await tester.pumpAndSettle();
      await tester.tap(locate);
      await tester.pumpAndSettle();
      expect(title('Alpha'), findsOneWidget);

      app.go('/library/songs');
      await tester.pumpAndSettle();
      expect(locate, findsNothing);
      app.go(AppState.vinylLibraryPath);
      await tester.pumpAndSettle();
      // When the recent album was removed, use newest added, not within the
      // currently selected release/title ordering.
      expect(title('Beta'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test('Apple catalog playback finds only a unique matching library sleeve', () {
    final app = AppState();
    addTearDown(app.dispose);
    const song = m.Track(
      id: 'song',
      name: 'Song',
      source: 'apple-music-catalog',
      album: m.Album(
        id: 'cn:123',
        name: 'Record',
        imageUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Music/abc/1200x1200cc.jpg',
      ),
    );
    Album sleeve(String id, String image) => Album(
      id: '@apple-music-catalog/$id',
      title: 'Record',
      artist: '',
      year: 2026,
      spine: 44,
      cover:
          'https://is3-ssl.mzstatic.com/image/thumb/Music/$image/600x600cc.jpg',
    );
    expect(
      app.vinylAlbumFor([
        sleeve('l.same', 'abc'),
        sleeve('l.other', 'different'),
      ], song),
      '@apple-music-catalog/l.same',
    );
    expect(
      app.vinylAlbumFor([sleeve('l.a', 'abc'), sleeve('l.b', 'abc')], song),
      isNull,
    );
    expect(app.vinylAlbumFor([sleeve('l.other', 'different')], song), isNull);
  });
}
