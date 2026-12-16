import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../l10n/l10n.dart';
import '../music/models.dart' as m;
import '../net/apple_new_releases.dart';
import '../plugin/apple_album_favorites.dart' show appleEditorialReleaseOp;
import '../plugin/plugin_source.dart';
import '../state.dart';
import '../system.dart';
import '../theme.dart';
import '../ui.dart';
import 'home_sections.dart' show CategoryNavCard;
import 'remote.dart' show Notice;

String appleNewReleasesLabel(BuildContext context) =>
    context.l10n.appleReleaseTitle;

typedef AppleReleaseFeedLoader = Future<AppleNewReleases> Function(
  AppleReleaseSection tab,
);
typedef AppleReleasePageLoader = Future<AppleNewReleases> Function(
  AppleReleaseSection tab,
  Uri room,
  int offset,
);

class AppleNewReleasesPage extends StatefulWidget {
  const AppleNewReleasesPage({super.key, this.loadFeed, this.loadPage});

  final AppleReleaseFeedLoader? loadFeed;
  final AppleReleasePageLoader? loadPage;

  @override
  State<AppleNewReleasesPage> createState() => _AppleNewReleasesPageState();
}

class _Feed {
  _Feed([this.data, this.updated]);
  AppleNewReleases? data;
  DateTime? updated;
  bool busy = false;
  bool paginating = false;
  bool failed = false;
  bool moreFailed = false;
}

class _AppleNewReleasesPageState extends State<AppleNewReleasesPage> {
  static final _cache =
      <AppleReleaseSection, ({AppleNewReleases data, DateTime updated})>{};
  final _feeds = <AppleReleaseSection, _Feed>{};
  final _scrolls = <AppleReleaseSection, RestoredScrollController>{};
  static const _tabs = [
    AppleReleaseSection.weekly,
    AppleReleaseSection.recent,
    AppleReleaseSection.rnb,
    AppleReleaseSection.jazz,
    AppleReleaseSection.upcoming,
  ];
  var _tab = _tabs.first;
  bool _pageCheckQueued = false;
  bool get _useCache => widget.loadFeed == null && widget.loadPage == null;

  _Feed _feed(AppleReleaseSection tab) => _feeds.putIfAbsent(tab, () {
    final saved = _useCache ? _cache[tab] : null;
    return _Feed(saved?.data, saved?.updated);
  });

  RestoredScrollController _scroll(AppleReleaseSection tab) =>
      _scrolls.putIfAbsent(
        tab,
        () => RestoredScrollController(
          store: context.appRead.scrollMemory,
          restorationKey: '/apple-new-releases/${tab.name}',
        )..addListener(_maybeLoadMore),
      );

  AppleReleaseCatalog? _catalog(AppState app) {
    final s = app.sources[appleNewReleasesSource];
    if (s is! PluginSource || !s.can(appleEditorialReleaseOp)) return null;
    return (room, offset, jazz) => s.raw(appleEditorialReleaseOp, {
      'room': room,
      'offset': offset,
      'jazz': jazz,
    });
  }

  @override
  void initState() {
    super.initState();
    _ensure(_tab);
  }

  @override
  void dispose() {
    for (final s in _scrolls.values) {
      s.dispose();
    }
    super.dispose();
  }

  void _select(AppleReleaseSection tab) {
    if (tab == _tab) return;
    setState(() => _tab = tab);
    _ensure(tab);
  }

  void _ensure(AppleReleaseSection tab) {
    final at = _feed(tab).updated;
    if (at == null ||
        DateTime.now().difference(at) > const Duration(minutes: 10)) {
      _refresh(tab, keepScroll: true);
    }
  }

  void _remember(AppleReleaseSection tab, _Feed feed, AppleNewReleases data) {
    feed.data = data;
    final at = feed.updated;
    if (_useCache && at != null) {
      _cache[tab] = (data: data, updated: at);
    }
  }

  Future<void> _refresh(
    AppleReleaseSection tab, {
    bool keepScroll = false,
  }) async {
    final feed = _feed(tab);
    if (feed.busy || feed.paginating) return;
    setState(() {
      feed.busy = true;
      feed.failed = false;
      feed.moreFailed = false;
    });
    try {
      final loader = widget.loadFeed;
      final catalog = _catalog(context.appRead);
      final data =
          await (loader?.call(tab) ??
              loadAppleNewReleases(tab: tab, catalog: catalog));
      if (!mounted) return;
      setState(() {
        feed.updated = DateTime.now();
        _remember(tab, feed, data);
      });
      if (!keepScroll && _tab == tab) {
        final controller = _scrolls[tab];
        if (controller != null && controller.hasClients) controller.jumpTo(0);
      }
    } catch (_) {
      if (mounted) setState(() => feed.failed = true);
    } finally {
      if (mounted) setState(() => feed.busy = false);
    }
  }

  void _maybeLoadMore() {
    if (_pageCheckQueued || !mounted) return;
    _pageCheckQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pageCheckQueued = false;
      if (!mounted || _feed(_tab).moreFailed) return;
      final s = _scrolls[_tab];
      if (s != null &&
          s.hasClients &&
          s.position.hasContentDimensions &&
          s.position.extentAfter < 540) {
        _loadMore(_tab);
      }
    });
  }

  Future<void> _loadMore(AppleReleaseSection tab) async {
    final feed = _feed(tab);
    final data = feed.data;
    final offset = data?.nextOffset;
    final loader = widget.loadPage;
    final catalog = _catalog(context.appRead);
    if (feed.busy ||
        feed.paginating ||
        data == null ||
        offset == null ||
        (loader == null && catalog == null)) {
      return;
    }
    setState(() {
      feed.paginating = true;
      feed.moreFailed = false;
    });
    try {
      final next =
          await (loader?.call(tab, data.url, offset) ??
              loadAppleReleaseCatalog(catalog!, tab, data.url, offset));
      if (mounted) setState(() => _remember(tab, feed, data.append(next)));
    } catch (_) {
      if (mounted) setState(() => feed.moreFailed = true);
    } finally {
      if (mounted) setState(() => feed.paginating = false);
    }
  }

  String _label(BuildContext context, AppleReleaseSection section) {
    final l = context.l10n;
    return switch (section) {
      AppleReleaseSection.recent => l.appleReleaseRecent,
      AppleReleaseSection.weekly => l.appleReleaseWeekly,
      AppleReleaseSection.rnb => 'R&B',
      AppleReleaseSection.jazz => l.appleReleaseJazz,
      AppleReleaseSection.upcoming => l.appleReleaseUpcoming,
    };
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final l = context.l10n;
    final tab = _tab;
    final feed = _feed(tab);
    final data = feed.data;
    final url = (data?.url ?? tab.fallback).toString();
    final albums = data?.albums ?? const <m.Album>[];
    final canPage =
        data?.more == true &&
        (widget.loadPage != null || _catalog(app) != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(40, 20, 40, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              tx(l.appleReleaseTitle, 44, w: w800, f: F.semi),
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  for (final section in _tabs)
                    Semantics(
                      selected: section == tab,
                      child: CategoryNavCard(
                        key: ValueKey('release-tab-${section.name}'),
                        item: m.Choice(title: _label(context, section)),
                        on: section == tab,
                        onTap: () => _select(section),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  tx('Apple Music · CN', 13, c: P.muted),
                  Btn(
                    label: feed.busy ? l.stateLoadingShort : l.actionReload,
                    size: BtnSize.s,
                    kind: BtnKind.secondary,
                    onTap: feed.busy || feed.paginating
                        ? null
                        : () => _refresh(tab),
                  ),
                  Btn(
                    label: l.appleReleaseOpenOriginal,
                    size: BtnSize.s,
                    kind: BtnKind.secondary,
                    onTap: () => openExternal(url),
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: ScrollEdgeFade(
            child: CustomScrollView(
              key: ValueKey(tab),
              controller: _scroll(tab),
              slivers: [
                if (feed.failed ||
                    (feed.busy && albums.isEmpty) ||
                    (data != null && albums.isEmpty))
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 40),
                    sliver: SliverToBoxAdapter(
                      child: Notice(
                        feed.failed
                            ? l.stateCouldNotLoad
                            : feed.busy
                            ? l.stateLoading
                            : l.stateNone,
                      ),
                    ),
                  ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 40),
                  sliver: _grid(context, app, albums),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(40, 16, 40, 140),
                  sliver: SliverToBoxAdapter(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: canPage
                          ? Btn(
                              key: const ValueKey('release-load-more'),
                              label: feed.paginating
                                  ? l.stateLoadingShort
                                  : feed.moreFailed
                                  ? l.actionRetry
                                  : l.actionLoadMore,
                              size: BtnSize.m,
                              kind: BtnKind.secondary,
                              onTap: feed.paginating || feed.busy
                                  ? null
                                  : () => _loadMore(tab),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _grid(
    BuildContext context,
    AppState app,
    List<m.Album> albums,
  ) => SliverLayoutBuilder(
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
            key: ValueKey(album.id),
            onTap: () {
              if (app.sources[appleNewReleasesSource] == null) {
                openExternal(
                  'https://music.apple.com/cn/album/${album.id.substring(3)}',
                );
                return;
              }
              app.go(
                AppState.remoteRoute('album', appleNewReleasesSource, album.id),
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
  );
}
