import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../cover_color.dart';
import '../data.dart';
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
  const VinylShelf({super.key, required this.albums});
  final List<Album> albums;

  @override
  State<VinylShelf> createState() => _VinylShelfState();
}

class _VinylShelfState extends State<VinylShelf>
    with SingleTickerProviderStateMixin {
  late final _position = AnimationController.unbounded(vsync: this);
  Timer? _wheelSettle;
  final _focus = FocusNode();
  bool _dragging = false;

  List<Album> get _albums => widget.albums;
  int _indexAt(int length) =>
      length == 0 ? 0 : _position.value.round().clamp(0, length - 1);
  int get _index => _indexAt(_albums.length);

  @override
  void initState() {
    super.initState();
    final saved = context.appRead.shelfId;
    _position.value = math
        .max(0, _albums.indexWhere((album) => album.id == saved))
        .toDouble();
  }

  @override
  void didUpdateWidget(VinylShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.albums, _albums)) return;
    final old = oldWidget.albums;
    final current = old.isEmpty
        ? context.appRead.shelfId
        : old[_indexAt(old.length)].id;
    final retained = _albums.indexWhere((album) => album.id == current);
    _wheelSettle?.cancel();
    _dragging = false;
    _position.value = (retained >= 0 ? retained : _index).toDouble();
  }

  @override
  void dispose() {
    _wheelSettle?.cancel();
    _position.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _settle(num at) {
    if (_albums.isEmpty) return;
    final index = at.round().clamp(0, _albums.length - 1);
    _position.animateTo(
      index.toDouble(),
      duration: const Duration(milliseconds: 310),
      curve: Curves.easeOutCubic,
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
          _settle(_index - 1);
        } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
          _settle(_index + 1);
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
              _wheelSettle?.cancel();
              _focus.requestFocus();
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
                final delta = signal.scrollDelta;
                final dx =
                    delta.dx.abs() >= delta.dy.abs() * 0.5 && delta.dx != 0
                    ? delta.dx
                    : delta.dy;
                if (dx == 0) return;
                GestureBinding.instance.pointerSignalResolver.register(signal, (
                  _,
                ) {
                  _move((dx / pace).clamp(-1.4, 1.4));
                  _wheelSettle?.cancel();
                  _wheelSettle = Timer(
                    const Duration(milliseconds: 115),
                    () => _settle(_index),
                  );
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
                        IgnorePointer(
                          child: CoverTone(
                            coverId: center.cover,
                            builder: (_, palette) => DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: RadialGradient(
                                  center: const Alignment(0, -0.1),
                                  radius: 0.79,
                                  colors: [
                                    Color.lerp(
                                      P.ground,
                                      palette.deep,
                                      P.dark ? 0.84 : 0.22,
                                    )!,
                                    P.ground,
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: top - stageBleed,
                          left: 0,
                          right: 0,
                          height: size + 2 * stageBleed,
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
                                    onTap: () {
                                      _focus.requestFocus();
                                      if (i == _index &&
                                          (i - _position.value).abs() < 0.12) {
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

class _VinylRecord extends StatelessWidget {
  const _VinylRecord({
    super.key,
    required this.album,
    required this.distance,
    required this.size,
    required this.onTap,
  });

  final Album album;
  final double distance, size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final thickness = vinylThickness(size);
    final right = distance > 0;
    void openMenu(Offset point) =>
        showMenu(context, point, albumMenu(context, album));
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
                        behavior: HitTestBehavior.opaque,
                        onTap: onTap,
                        onSecondaryTapUp: (event) =>
                            openMenu(event.globalPosition),
                        child: ColoredBox(
                          color: palette.card,
                          child: Center(
                            child: RotatedBox(
                              quarterTurns: right ? 1 : 3,
                              child: tx(
                                album.title,
                                (thickness * 0.61).clamp(5.0, 11.0),
                                c: palette.onCard,
                                w: w700,
                                lines: 1,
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
                child: Tap(
                  key: ValueKey('vinyl-cover-${album.id}'),
                  tip: album.title,
                  onMenu: openMenu,
                  selected: distance.abs() < 0.5,
                  onTap: onTap,
                  builder: (_, _, _) =>
                      Cover(album.cover, w: size, h: size, r: 0),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
