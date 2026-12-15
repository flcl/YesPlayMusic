import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../cover_color.dart';
import '../data.dart';
import '../l10n/l10n.dart';
import '../state.dart';
import '../theme.dart';
import '../ui.dart';

String vinylShelfLabel(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'zh'
    ? '黑胶视图'
    : 'Vinyl view';

const vinylSpineWidth = 13.0;

/// Signed distance is measured in albums. Fractional positions smoothly make
/// the approaching cover turn front-on instead of flipping at selection time.
({double x, double yaw, double scale}) vinylPose(double distance, double size) {
  final d = distance.abs();
  final open = (1 - d).clamp(0.0, 1.0);
  final signed = distance.sign;
  return (
    x: signed * size * (0.36 * d + 0.31 * (1 - open)),
    yaw: -signed * (1.18 * (1 - open) + 0.12 * (d - 1).clamp(0.0, 1.0)),
    scale: 1 - 0.12 * d.clamp(0.0, 1.0) - 0.035 * (d - 1).clamp(0.0, 3.0),
  );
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
            380.0,
            math.min(
              box.maxWidth * 0.46,
              math.max(0.0, box.maxHeight - 122) * 0.72,
            ),
          );
          if (_albums.isEmpty || size < 70) return const SizedBox.expand();
          final pace = math.max(105.0, size * 0.48);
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
                  final order =
                      <int>[
                        for (
                          var i = math.max(0, _index - 5);
                          i <= math.min(_albums.length - 1, _index + 5);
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
                        for (final i in order)
                          Positioned(
                            key: ValueKey((i, _albums[i].id)),
                            width: size,
                            height: size,
                            left:
                                (box.maxWidth - size) / 2 +
                                vinylPose(i - _position.value, size).x,
                            top:
                                (box.maxHeight - size) * 0.42 +
                                math.min(22.0, (i - _position.value).abs() * 5),
                            child: _VinylRecord(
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
                          ),
                        Align(
                          alignment: const Alignment(0, 0.74),
                          child: IgnorePointer(
                            child: SizedBox(
                              width: math.min(box.maxWidth - 32, size + 150),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  tx(center.title, 22, w: w800, lines: 1),
                                  const SizedBox(height: 6),
                                  tx(center.artist, 13, c: P.muted, lines: 1),
                                ],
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
    final pose = vinylPose(distance, size);
    final angled = (distance.abs() * 1.8).clamp(0.0, 1.0);
    final toRight = distance > 0;
    final spineEdge = toRight ? Alignment.centerLeft : Alignment.centerRight;
    final matrix = Matrix4.identity()
      ..setEntry(3, 2, 0.0016)
      ..rotateY(pose.yaw);
    return Transform.scale(
      scale: pose.scale,
      child: Transform(
        alignment: Alignment.center,
        transform: matrix,
        child: SizedBox.square(
          dimension: size,
          child: Tap(
            tip: album.title,
            selected: distance.abs() < 0.5,
            onTap: onTap,
            builder: (_, _, _) => Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(5),
                    boxShadow: [
                      BoxShadow(
                        color: ba(0.26),
                        blurRadius: 24,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  child: Cover(album.cover, w: size, h: size, r: 5),
                ),
                if (angled > 0.01)
                  Align(
                    alignment: spineEdge,
                    child: FractionalTranslation(
                      translation: Offset(toRight ? -1 : 1, 0),
                      child: Transform(
                        alignment: toRight
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        transform: Matrix4.rotationY(toRight ? 1.0 : -1.0),
                        child: CoverTone(
                          coverId: album.cover,
                          builder: (_, palette) => Container(
                            width: vinylSpineWidth,
                            height: size - 5,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: palette.card.withValues(alpha: angled),
                              borderRadius: BorderRadius.circular(2),
                            ),
                            child: RotatedBox(
                              quarterTurns: toRight ? 1 : 3,
                              child: tx(
                                album.title,
                                8,
                                c: palette.onCard.withValues(alpha: angled),
                                w: w700,
                                lines: 1,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
