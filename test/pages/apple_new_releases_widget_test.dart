import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/net/apple_new_releases.dart';
import 'package:yesplaymusic/pages/apple_new_releases.dart';
import 'package:yesplaymusic/state.dart';

import 'pages_smoke_test.dart' show appFor, prepareEnv;

void main() {
  setUpAll(prepareEnv);
  testWidgets('new releases tabs keep separate feeds and append a page once', (
    t,
  ) async {
    t.view.physicalSize = const Size(1280, 850);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final app = AppState();
    addTearDown(app.dispose);
    final requested = <AppleReleaseSection>[];
    final pages = <(AppleReleaseSection, int)>[];
    await t.pumpWidget(
      appFor(
        app,
        child: AppleNewReleasesPage(
          loadFeed: (tab) async {
            requested.add(tab);
            return AppleNewReleases(tab.fallback, [
              m.Album(id: 'cn:1', name: '${tab.name}-first'),
            ], 100);
          },
          loadPage: (tab, room, offset) async {
            pages.add((tab, offset));
            return AppleNewReleases(room, const [
              m.Album(id: 'cn:1', name: 'duplicate'),
              m.Album(id: 'cn:2', name: 'next record'),
            ]);
          },
        ),
      ),
    );
    await t.pumpAndSettle();
    final weekly = find.byKey(const ValueKey('release-tab-weekly'));
    final recent = find.byKey(const ValueKey('release-tab-recent'));
    expect(t.getTopLeft(weekly).dx, lessThan(t.getTopLeft(recent).dx));
    expect(find.text('weekly-first'), findsOneWidget);
    expect(find.text('recent-first'), findsNothing);
    expect(requested, [AppleReleaseSection.weekly]);
    expect(find.text('爵士'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('release-tab-jazz')));
    await t.pumpAndSettle();
    expect(find.text('jazz-first'), findsOneWidget);
    expect(find.text('weekly-first'), findsNothing);
    await t.tap(find.byKey(const ValueKey('release-load-more')));
    await t.pumpAndSettle();
    expect(pages, [(AppleReleaseSection.jazz, 100)]);
    expect(find.text('next record'), findsOneWidget);
    expect(find.text('duplicate'), findsNothing);
    expect(find.byKey(const ValueKey('release-load-more')), findsNothing);
    await t.tap(recent);
    await t.pumpAndSettle();
    expect(find.text('recent-first'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('release-tab-jazz')));
    await t.pumpAndSettle();
    expect(find.text('next record'), findsOneWidget);
    expect(requested, [
      AppleReleaseSection.weekly,
      AppleReleaseSection.jazz,
      AppleReleaseSection.recent,
    ]);
    expect(t.takeException(), isNull);
  });
}
