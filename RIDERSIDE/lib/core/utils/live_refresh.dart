import 'dart:async';

/// Refetches on live changes without overlapping requests or losing the last
/// change: whatever arrives while it cannot fetch is fetched once afterwards.
class LiveRefresh {
  LiveRefresh({required this.fetch, required this.blocked});

  final Future<void> Function() fetch;

  /// The owner cannot take new data right now.
  final bool Function() blocked;

  bool _fetching = false;
  bool _missed = false;

  void request() {
    _missed = true;
    retryMissed();
  }

  void retryMissed() {
    if (!_missed || _fetching || blocked()) return;
    _missed = false;
    _fetching = true;
    unawaited(
      fetch().whenComplete(() {
        _fetching = false;
        retryMissed();
      }),
    );
  }
}
