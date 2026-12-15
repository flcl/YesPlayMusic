import 'package:flutter/widgets.dart';

import '../l10n/l10n.dart';
import '../state.dart';
import '../theme.dart';
import '../ui.dart';

/// This control never guesses a state from the success of a mutation alone.
class AlbumFavoriteButton extends StatefulWidget {
  const AlbumFavoriteButton({
    super.key,
    required this.app,
    required this.albumId,
  });

  final AppState app;
  final String albumId;

  @override
  State<AlbumFavoriteButton> createState() => _AlbumFavoriteButtonState();
}

class _AlbumFavoriteButtonState extends State<AlbumFavoriteButton> {
  bool? _favorite;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    bool? state;
    try {
      state = await widget.app.readAlbumFavorite(widget.albumId);
    } catch (_) {
      // Leave it unknown. The button can only add, not undo, until readback.
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _favorite = state;
    });
  }

  Future<void> _tap() async {
    if (_busy) return;
    final previous = _favorite;
    setState(() => _busy = true);
    try {
      // From unknown status the only safe operation is idempotent add.
      final confirmed = await widget.app.writeAlbumFavorite(
        widget.albumId,
        previous != true,
      );
      if (mounted) setState(() => _favorite = confirmed);
    } catch (e) {
      if (mounted) {
        showToast(widget.app.albumFavoriteError(e));
        // A write can succeed even when read-back fails. Re-read rather than
        // presenting the previous value as certain.
        await _load();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final tip = _busy
        ? l.stateLoading
        : switch (_favorite) {
            true => l.appleAlbumUnfavorite,
            false => l.appleAlbumFavorite,
            null => l.appleAlbumFavorite,
          };
    return Semantics(
      button: true,
      enabled: !_busy,
      label: tip,
      toggled: _favorite,
      child: Tap(
        tip: tip,
        onTap: _busy ? null : _tap,
        builder: (_, hover, pressed) => Container(
          width: 48,
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: P.dark ? wa(hover ? 0.12 : 0.08) : ba(hover ? 0.10 : 0.06),
          ),
          child: ExcludeSemantics(
            child: tx(
              _busy ? '…' : (_favorite == true ? '★' : '☆'),
              20,
              c: _favorite == true ? accent : (_favorite == null ? P.faint : P.ink),
            ),
          ),
        ),
      ),
    );
  }
}
