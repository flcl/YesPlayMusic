import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../l10n/l10n.dart';
import '../net/apple_new_releases.dart';
import '../state.dart';
import '../system.dart';
import '../theme.dart';
import '../ui.dart';
import 'remote.dart' show Notice;

String appleNewReleasesLabel(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'zh'
    ? '新发行'
    : 'New Releases';

class AppleNewReleasesPage extends StatefulWidget {
  const AppleNewReleasesPage({super.key});

  @override
  State<AppleNewReleasesPage> createState() => _AppleNewReleasesPageState();
}

class _AppleNewReleasesPageState extends State<AppleNewReleasesPage> {
  static AppleNewReleases? _cached;
  static DateTime? _lastLoaded;
  static Future<AppleNewReleases>? _inFlight;
  late final RestoredScrollController _scroll;
  AppleNewReleases? _data = _cached;
  bool _busy = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _scroll = RestoredScrollController(
      store: context.appRead.scrollMemory,
      restorationKey: '/apple-new-releases',
    );
    final lastLoaded = _lastLoaded;
    if (lastLoaded == null ||
        DateTime.now().difference(lastLoaded) > const Duration(minutes: 10)) {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final data = await (_inFlight ??= loadAppleNewReleases()
          .then((data) {
            _cached = data;
            _lastLoaded = DateTime.now();
            return data;
          })
          .whenComplete(() {
            _inFlight = null;
          }));
      if (mounted) setState(() => _data = data);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final cn = Localizations.localeOf(context).languageCode == 'zh';
    final data = _data;
    final albums = data?.albums ?? const [];
    final title = appleNewReleasesLabel(context);
    final officialUrl = (data?.url ?? appleNewReleasesFallback).toString();
    return ScrollEdgeFade(
      child: CustomScrollView(
        controller: _scroll,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(40, 20, 40, 26),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  tx(title, 44, w: w800, f: F.semi),
                  const SizedBox(height: 10),
                  tx(
                    cn
                        ? 'Apple Music 中国大陆 · 新近发布'
                        : 'Apple Music China mainland',
                    14,
                    c: P.muted,
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      Btn(
                        label: _busy
                            ? context.l10n.stateLoading
                            : (cn ? '刷新' : 'Refresh'),
                        size: BtnSize.m,
                        kind: BtnKind.secondary,
                        onTap: _busy ? null : _refresh,
                      ),
                      Btn(
                        label: cn ? 'Apple Music 原页' : 'Open in Apple Music',
                        size: BtnSize.m,
                        kind: BtnKind.secondary,
                        onTap: () => openExternal(officialUrl),
                      ),
                    ],
                  ),
                  if (_failed)
                    Notice(
                      cn
                          ? '未能刷新，稍后可重试。'
                          : 'Could not refresh. Please try again.',
                    ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 40),
            sliver: SliverLayoutBuilder(
              builder: (_, constraints) {
                const gap = 20.0;
                final width = constraints.crossAxisExtent;
                final columns = math.max(1, ((width + gap) / 194).floor());
                final tile = (width - (columns - 1) * gap) / columns;
                return SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: gap,
                    crossAxisSpacing: gap,
                    mainAxisExtent: tile + 52,
                  ),
                  itemCount: albums.length,
                  itemBuilder: (context, index) {
                    final album = albums[index];
                    return Tap(
                      onTap: () {
                        if (app.sources[appleNewReleasesSource] == null) {
                          openExternal(
                            'https://music.apple.com/cn/album/${album.id.substring(3)}',
                          );
                          return;
                        }
                        app.go(
                          AppState.remoteRoute(
                            'album',
                            appleNewReleasesSource,
                            album.id,
                          ),
                        );
                      },
                      builder: (_, hovered, pressed) => PressScale(
                        pressed: pressed,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            LayoutBuilder(
                              builder: (_, size) => Cover(
                                album.imageUrl,
                                w: size.maxWidth,
                                h: size.maxWidth,
                                r: 14,
                              ),
                            ),
                            const SizedBox(height: 7),
                            tx(
                              album.name,
                              14,
                              w: w700,
                              c: hovered ? accent : P.ink,
                              lines: 1,
                            ),
                            tx(
                              album.artists.map((a) => a.name).join('、'),
                              12,
                              c: P.faint,
                              lines: 1,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(40, 16, 40, 140),
            sliver: SliverToBoxAdapter(
              child: data?.more != true
                  ? const SizedBox.shrink()
                  : Align(
                      alignment: Alignment.centerLeft,
                      child: Btn(
                        label: cn ? '去 Apple Music 看更多' : 'More on Apple Music',
                        size: BtnSize.m,
                        kind: BtnKind.secondary,
                        onTap: () => openExternal(officialUrl),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
