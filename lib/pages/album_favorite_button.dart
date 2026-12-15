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
  bool _syncing = false;
  bool _unconfirmed = false;

  @override
  void initState() {
    super.initState();
    _favorite = widget.app.cachedAlbumFavorite(widget.albumId);
    _busy = _favorite == null;
    _load();
  }

  Future<void> _load() async {
    bool? state;
    try {
      state = await widget.app.readAlbumFavorite(widget.albumId);
    } catch (_) {
      // Leave it unknown. The button can only add, not undo, until readback.
    }
    if (!mounted || _syncing) return;
    setState(() {
      _busy = false;
      _favorite = state ?? _favorite;
    });
  }

  Future<void> _tap() async {
    if (_busy || _syncing) return;
    final previous = _favorite;
    final desired = previous != true;
    setState(() {
      _syncing = true;
      _unconfirmed = false;
      _favorite = desired;
    });
    try {
      final receipt = await widget.app.writeAlbumFavorite(widget.albumId, desired);
      final confirmed = await receipt.confirmation;
      if (!mounted) return;
      setState(() {
        _syncing = false;
        _unconfirmed = confirmed == null;
        _favorite = confirmed;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _syncing = false;
        _favorite = previous;
      });
      showToast(widget.app.albumFavoriteError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final tip = _busy || _syncing
        ? l.stateLoading
        : _unconfirmed
        ? l.appleAlbumFavoriteUnconfirmed
        : switch (_favorite) {
            true => l.appleAlbumUnfavorite,
            false => l.appleAlbumFavorite,
            null => l.appleAlbumFavorite,
          };
    return Semantics(
      button: true,
      enabled: !_busy && !_syncing,
      label: tip,
      toggled: _syncing ? null : _favorite,
      child: Tap(
        tip: tip,
        onTap: _busy || _syncing ? null : _tap,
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
              c: _syncing || _favorite == null
                  ? P.faint
                  : (_favorite == true ? accent : P.ink),
            ),
          ),
        ),
      ),
    );
  }
}
