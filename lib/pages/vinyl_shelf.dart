import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../cover_color.dart';
import '../data.dart';
import '../l10n/l10n.dart';
import '../menus.dart';
import '../state.dart';
import '../theme.dart';
import '../ui.dart';

String vinylShelfLabel(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'zh'
    ? '黑胶视图'
    : 'Vinyl view';

/// One camera for the entire rack. Its optical axis goes through the
/// center cover; translation belongs inside projection, not after it.
({double x, double yaw, double scale}) vinylPose(double distance, double size) {
  final d = distance.abs();
  final side = d.clamp(0.0, 1.0);
  return (
    x: distance.sign * size * (0.77 * side + 0.245 * math.max(0.0, d - 1)),
    yaw: -distance.sign * (1.31 * side + 0.055 * (d - 1).clamp(0.0, 1.0)),
    scale: 1 - 0.12 * side - 0.02 * (d - 1).clamp(0.0, 5.0),
  );
}

double vinylThickness(double size) => size * 0.048;
Matrix4 vinylSpineTurn(bool right) =>
    Matrix4.rotationY(right ? math.pi / 2 : -math.pi / 2);

Matrix4 vinylProjection(double distance, double size) {
  final pose = vinylPose(distance, size);
  return Matrix4.identity()
    ..setEntry(3, 2, -1 / (size * 2.65))
    ..translateByDouble(
      pose.x,
      0.0,
      -size * 0.16 * distance.abs().clamp(0.0, 1.0),
      1.0,
    )
    ..rotateY(pose.yaw)
    ..scaleByDouble(pose.scale, pose.scale, pose.scale, 1.0);
}

/// Resolve right-clicks against the painted cover/spine polygons. The
/// edge-on local spine transform alone has no 2-D area to hit-test.
bool vinylRecordContains(double distance, double size, Offset point) {
  final matrix = vinylProjection(distance, size);
  final half = size / 2;
  bool hits(Matrix4 transform, double x0, double x1) =>
      (Path()..addPolygon([
            for (final p in [
              Offset(x0, -half),
              Offset(x1, -half),
              Offset(x1, half),
              Offset(x0, half),
            ])
              MatrixUtils.transformPoint(transform, p),
          ], true))
          .contains(point);

  if (hits(matrix, -half, half)) return true;
  if (distance == 0) return false;
  final right = distance > 0;
  final spine = matrix.clone()
    ..translateByDouble(right ? half : -half, 0, 0, 1)
    ..multiply(vinylSpineTurn(right));
  return hits(spine, 0, (right ? 1 : -1) * vinylThickness(size));
}

class VinylGlyph extends CustomPainter {
  const VinylGlyph(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final edge = size.shortestSide;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = edge * 0.081;
    canvas.drawCircle(center, edge * 0.40, paint);
    canvas.drawCircle(center, edge * 0.085, paint);
    final groove = Rect.fromCircle(center: center, radius: edge * 0.26);
    canvas.drawArc(groove, 3.5, 1.15, false, paint);
    canvas.drawArc(groove, 0.36, 1.15, false, paint);
  }

  @override
  bool shouldRepaint(VinylGlyph oldDelegate) => oldDelegate.color != color;
}

class VinylShelf extends StatefulWidget {
  const VinylShelf({
    super.key,
    required this.albums,
    this.openAtPlayback = false,
    this.albumsLoading = false,
  });
  final List<Album> albums;
  final bool openAtPlayback, albumsLoading;

  @override
  State<VinylShelf> createState() => _VinylShelfState();
}

class _VinylShelfState extends State<VinylShelf>
    with SingleTickerProviderStateMixin {
  late final _position = AnimationController.unbounded(vsync: this);
  late int _stepTarget;
  final _focus = FocusNode();
  bool _dragging = false;
  bool _opening = false;
  late final AppState _app;
  late final _openingTrack = _app.vinylOpeningTrack;

  List<Album> get _albums => widget.albums;
  int _indexAt(int length) =>
      length == 0 ? 0 : _position.value.round().clamp(0, length - 1);
  int get _index => _indexAt(_albums.length);

  @override
  void initState() {
    super.initState();
    _app = context.appRead;
    _app.vinylLocateRequest.addListener(_locatePlaying);
    _opening = widget.openAtPlayback;
    final opening = _opening ? _openingIndex() : null;
    final saved = _albums.indexWhere((album) => album.id == _app.shelfId);
    _stepTarget = opening ?? math.max(0, saved);
    _position.value = _stepTarget.toDouble();
    if (widget.openAtPlayback) _publishAfterFrame();
  }

  // An album can arrive on a later page. Don't finalize the latest-album
  // fallback while the source is still filling its first snapshot.
  int? _openingIndex() {
    if (_albums.isEmpty) return null;
    final id = _app.vinylAlbumFor(_albums, _openingTrack);
    if (id != null || !widget.albumsLoading) _opening = false;
    if (id != null) return _albums.indexWhere((a) => a.id == id);
    final withAdded = _albums.any((a) => a.added != null);
    DateTime? date(Album a) => withAdded
        ? a.added
        : a.released ?? (a.year > 0 ? DateTime(a.year) : null);
    var best = 0;
    var newest = date(_albums.first);
    for (var i = 1; i < _albums.length; i++) {
      final next = date(_albums[i]);
      if (next != null && (newest == null || next.isAfter(newest))) {
        best = i;
        newest = next;
      }
    }
    return best;
  }

  void _publishAfterFrame() {
    if (_albums.isEmpty) return;
    final id = _albums[_stepTarget].id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _app.path != AppState.vinylLibraryPath ||
          _albums.isEmpty ||
          _albums[_stepTarget].id != id) {
        return;
      }
      if (_app.shelfId != id) _app.update(() => _app.shelfId = id);
    });
  }

  void _locatePlaying() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _app.path != AppState.vinylLibraryPath) return;
      final id = _app.vinylAlbumFor(_albums, _app.track.ref);
      final index = _albums.indexWhere((a) => a.id == id);
      if (index >= 0) {
        _dragging = false;
        // A distant jump still finishes with a short, legible slide.
        final distance = index - _position.value;
        if (distance.abs() > 7) _position.value = index - 7 * distance.sign;
        _settle(index, wheel: true);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didUpdateWidget(VinylShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed = !identical(oldWidget.albums, _albums);
    if (!changed &&
        (!_opening || oldWidget.albumsLoading == widget.albumsLoading)) {
      return;
    }
    final opening = _opening ? _openingIndex() : null;
    final old = oldWidget.albums;
    final current = old.isEmpty
        ? context.appRead.shelfId
        : old[_indexAt(old.length)].id;
    final retained = _albums.indexWhere((album) => album.id == current);
    _dragging = false;
    _stepTarget = opening ?? (retained >= 0 ? retained : _index);
    _position.value = _stepTarget.toDouble();
    if (widget.openAtPlayback) _publishAfterFrame();
  }

  @override
  void dispose() {
    _app.vinylLocateRequest.removeListener(_locatePlaying);
    _position.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _settle(num at, {bool wheel = false}) {
    if (_albums.isEmpty) return;
    _opening = false;
    final index = at.round().clamp(0, _albums.length - 1);
    _stepTarget = index;
    _position.animateTo(
      index.toDouble(),
      duration: Duration(milliseconds: wheel ? 520 : 310),
      curve: wheel ? const SpringCurve(bounce: 0.06) : Curves.easeOutCubic,
    );
    final app = context.appRead;
    final id = _albums[index].id;
    if (app.shelfId != id) app.update(() => app.shelfId = id);
  }

  void _move(double amount) {
    if (_albums.isEmpty) return;
    _position.value = (_position.value + amount).clamp(
      0.0,
      _albums.length - 1.0,
    );
  }

  void _open(int index) =>
      context.appRead.go(AppState.albumRoute(_albums[index].id));

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: (_, event) {
        if (_albums.isEmpty ||
            (event is! KeyDownEvent && event is! KeyRepeatEvent)) {
          return KeyEventResult.ignored;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
          _settle(_stepTarget - 1);
        } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
          _settle(_stepTarget + 1);
        } else if (event.logicalKey == LogicalKeyboardKey.enter) {
          _open(_index);
        } else {
          return KeyEventResult.ignored;
        }
        return KeyEventResult.handled;
      },
      child: LayoutBuilder(
        builder: (_, box) {
          final size = math.min(
            520.0,
            math.min(box.maxWidth * 0.46, box.maxHeight - 104),
          );
          if (_albums.isEmpty || size < 70) return const SizedBox.expand();
          const captionGap = 16.0;
          const captionHeight = 48.0;
          const stageBleed = 20.0;
          final top = (box.maxHeight - size - captionGap - captionHeight) / 2;
          final pace = math.max(105.0, size * 0.40);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (_) {
              _focus.requestFocus();
              _opening = false;
              _position.stop();
              _dragging = true;
            },
            onHorizontalDragUpdate: (d) {
              if (_dragging) _move(-d.delta.dx / pace);
            },
            onHorizontalDragEnd: (d) {
              if (!_dragging) return;
              _dragging = false;
              final velocity = d.primaryVelocity ?? 0;
              _settle(_position.value - (velocity / 1800).clamp(-1.0, 1.0));
            },
            onHorizontalDragCancel: () {
              if (!_dragging) return;
              _dragging = false;
              _settle(_index);
            },
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerSignal: (signal) {
                if (signal is! PointerScrollEvent || _dragging) return;
                // Match Coverflow: the stronger axis wins; one notch is one
                // album regardless of delta, and keeps the spring.
                final delta = signal.scrollDelta;
                final d = delta.dx.abs() > delta.dy.abs() ? delta.dx : delta.dy;
                if (d.abs() <= 4) return;
                GestureBinding.instance.pointerSignalResolver.register(signal, (
                  _,
                ) {
                  _settle(_stepTarget + d.sign.toInt(), wheel: true);
                });
              },
              child: AnimatedBuilder(
                animation: _position,
                builder: (_, _) {
                  final center = _albums[_index];
                  final reach = (box.maxWidth / size / 0.62).ceil().clamp(
                    5,
                    10,
                  );
                  final order =
                      <int>[
                        for (
                          var i = math.max(0, _index - reach);
                          i <= math.min(_albums.length - 1, _index + reach);
                          i++
                        )
                          i,
                      ]..sort(
                        (a, b) => (b - _position.value).abs().compareTo(
                          (a - _position.value).abs(),
                        ),
                      );
                  return ClipRect(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Positioned(
                          top: top - stageBleed,
                          left: 0,
                          right: 0,
                          height: size + 2 * stageBleed,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onSecondaryTapUp: (event) {
                              final center = Offset(
                                box.maxWidth / 2,
                                size / 2 + stageBleed,
                              );
                              for (final i in order.reversed) {
                                if (vinylRecordContains(
                                  i - _position.value,
                                  size,
                                  event.localPosition - center,
                                )) {
                                  showMenu(
                                    context,
                                    event.globalPosition,
                                    albumMenu(context, _albums[i]),
                                  );
                                  break;
                                }
                              }
                            },
                            child: ShaderMask(
                              blendMode: BlendMode.dstIn,
                              shaderCallback: (bounds) => const LinearGradient(
                                colors: [
                                  Color(0x00ffffff),
                                  Color(0xffffffff),
                                  Color(0xffffffff),
                                  Color(0x00ffffff),
                                ],
                                stops: [0, 0.105, 0.895, 1],
                              ).createShader(bounds),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  for (final i in order)
                                    _VinylRecord(
                                      key: ValueKey((i, _albums[i].id)),
                                      album: _albums[i],
                                      distance: i - _position.value,
                                      size: size,
                                      onPlay:
                                          i == _index &&
                                              (i - _position.value).abs() < 0.12
                                          ? () => context.appRead.playAlbumById(
                                              center.id,
                                              shuffled: false,
                                            )
                                          : null,
                                      onTap: () {
                                        _focus.requestFocus();
                                        if (i == _index &&
                                            (i - _position.value).abs() <
                                                0.12) {
                                          _open(i);
                                        } else {
                                          _settle(i);
                                        }
                                      },
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 16,
                          right: 16,
                          top: top + size + captionGap,
                          child: IgnorePointer(
                            child: Center(
                              child: SizedBox(
                                key: const ValueKey('vinyl-caption'),
                                width: math.min(box.maxWidth - 32, size + 150),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    tx(center.title, 24, w: w800, lines: 1),
                                    const SizedBox(height: 4),
                                    tx(center.artist, 13, c: P.muted, lines: 1),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }
}

class _VinylRecord extends StatefulWidget {
  const _VinylRecord({
    super.key,
    required this.album,
    required this.distance,
    required this.size,
    required this.onTap,
    this.onPlay,
  });

  final Album album;
  final double distance, size;
  final VoidCallback onTap;
  final VoidCallback? onPlay;

  @override
  State<_VinylRecord> createState() => _VinylRecordState();
}

class _VinylRecordState extends State<_VinylRecord> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final _VinylRecord(:album, :distance, :size, :onTap, :onPlay) = widget;
    final thickness = vinylThickness(size);
    final right = distance > 0;
    return Transform(
      alignment: Alignment.center,
      transform: vinylProjection(distance, size),
      child: Center(
        child: SizedBox(
          width: size + 2 * thickness,
          height: size,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              if (distance != 0)
                Positioned(
                  left: right ? size + thickness : 0,
                  width: thickness,
                  height: size,
                  // Both planes share the cover's full-height edge at z=0.
                  // An exact 90° turn puts the far edge at z=-thickness.
                  child: Transform(
                    alignment: right
                        ? Alignment.centerLeft
                        : Alignment.centerRight,
                    transform: vinylSpineTurn(right),
                    child: CoverTone(
                      coverId: album.cover,
                      builder: (_, palette) => GestureDetector(
                        key: ValueKey('vinyl-spine-${album.id}'),
                        behavior: HitTestBehavior.opaque,
                        onTap: onTap,
                        child: ColoredBox(
                          color: palette.card,
                          child: Center(
                            child: RotatedBox(
                              quarterTurns: right ? 1 : 3,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      flex: 3,
                                      child: tx(
                                        album.title,
                                        (thickness * 0.61).clamp(5.0, 11.0),
                                        c: palette.onCard,
                                        w: w700,
                                        lines: 1,
                                      ),
                                    ),
                                    if (album.artist.isNotEmpty) ...[
                                      const SizedBox(width: 6),
                                      Flexible(
                                        flex: 2,
                                        child: tx(
                                          album.artist,
                                          (thickness * 0.57).clamp(5.0, 10.0),
                                          c: palette.onCard.withValues(
                                            alpha: 0.68,
                                          ),
                                          w: FontWeight.w400,
                                          lines: 1,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: thickness,
                width: size,
                height: size,
                child: MouseRegion(
                  onEnter: (_) => setState(() => _hovered = true),
                  onExit: (_) => setState(() => _hovered = false),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Tap(
                        key: ValueKey('vinyl-cover-${album.id}'),
                        tip: album.title,
                        selected: distance.abs() < 0.5,
                        onTap: onTap,
                        builder: (_, _, _) =>
                            Cover(album.cover, w: size, h: size, r: 0),
                      ),
                      if (_hovered && onPlay != null)
                        Positioned(
                          right: (size * 0.035).clamp(8.0, 18.0),
                          bottom: (size * 0.035).clamp(8.0, 18.0),
                          child: Tap(
                            key: ValueKey('vinyl-play-${album.id}'),
                            tip: context.l10n.actionPlay,
                            onTap: onPlay,
                            builder: (_, hover, pressed) => PressScale(
                              pressed: pressed,
                              hover: hover,
                              up: 1.06,
                              child: Container(
                                width: (size * 0.12).clamp(34.0, 52.0),
                                height: (size * 0.12).clamp(34.0, 52.0),
                                alignment: Alignment.center,
                                decoration: const BoxDecoration(
                                  color: white,
                                  shape: BoxShape.circle,
                                ),
                                child: const Ico(
                                  'play',
                                  size: 22,
                                  color: darkInk,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
