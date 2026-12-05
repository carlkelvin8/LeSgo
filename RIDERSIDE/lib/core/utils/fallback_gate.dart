/// Thins out fallback polling while live updates are working: the poll stays as
/// a safety net, at a slower pace.
class FallbackGate {
  FallbackGate({
    this.whileLive = const Duration(seconds: 60),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Duration whileLive;
  final DateTime Function() _clock;
  DateTime? _last;

  /// Whether this tick should fetch. Without live updates every tick does.
  bool due({required bool live}) {
    final now = _clock();
    final last = _last;
    if (live && last != null && now.difference(last) < whileLive) return false;
    _last = now;
    return true;
  }
}
