import 'package:flutter/foundation.dart' show ValueKey;
import 'package:flutter/gestures.dart';
import 'package:flutter/painting.dart' show MatrixUtils;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/data.dart';
import 'package:yesplaymusic/pages/vinyl_shelf.dart';
import 'package:yesplaymusic/state.dart';
import 'package:yesplaymusic/ui/menu.dart';

import 'pages_smoke_test.dart' show appFor, prepareEnv;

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
}
