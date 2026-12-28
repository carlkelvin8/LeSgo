import 'dart:convert';
import 'dart:math';

/// Gives each booking one key, so sending it again never books twice.
///
/// When a reply is lost (timeout, dropped connection, server error) nobody knows
/// whether the booking was made. The key then stays open, and the same booking
/// sent again reuses it: the server answers with the first booking. A clear
/// answer, yes or no, closes the key.
class IdempotentRequests {
  IdempotentRequests({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static const header = 'Idempotency-Key';

  /// After this long, the same booking is a new wish and not a retry.
  static const keepFor = Duration(minutes: 10);

  final DateTime Function() _now;
  final _open = <String, ({String key, DateTime since})>{};
  final _random = Random.secure();

  /// Runs [send] with the key for [request]. [outcomeUnknown] tells whether an
  /// error leaves it open if the server did the work.
  Future<T> run<T>(
    Object? request,
    Future<T> Function(String key) send, {
    required bool Function(Object error) outcomeUnknown,
  }) async {
    final intent = jsonEncode(request);
    _open.removeWhere((_, e) => _now().difference(e.since) >= keepFor);
    final key =
        (_open[intent] ??= (key: _newKey(), since: _now())).key;
    try {
      final result = await send(key);
      _close(intent, key);
      return result;
    } catch (error) {
      if (!outcomeUnknown(error)) _close(intent, key);
      rethrow;
    }
  }

  void _close(String intent, String key) {
    if (_open[intent]?.key == key) _open.remove(intent);
  }

  String _newKey() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}
