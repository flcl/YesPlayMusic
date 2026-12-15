import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/data.dart';
import 'package:yesplaymusic/pages/vinyl_shelf.dart';
import 'package:yesplaymusic/state.dart';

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
    expect(vinylPose(0.35, 320).yaw.abs(), lessThan(right.yaw.abs()));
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
