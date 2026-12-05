import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lezgo_rider/core/utils/live_refresh.dart';

void main() {
  late int fetches;
  late bool blocked;
  Completer<void>? inFlight;
  late LiveRefresh refresh;

  setUp(() {
    fetches = 0;
    blocked = false;
    inFlight = null;
    refresh = LiveRefresh(
      blocked: () => blocked,
      fetch: () async {
        fetches++;
        await inFlight?.future;
      },
    );
  });

  test('changes during a fetch cause exactly one more', () async {
    inFlight = Completer<void>();
    refresh.request();
    refresh.request();
    refresh.request();
    expect(fetches, 1);

    inFlight!.complete();
    await Future<void>.delayed(Duration.zero);
    expect(fetches, 2);
  });

  test('a change while the screen is busy is fetched afterwards', () async {
    blocked = true;
    refresh.request();
    expect(fetches, 0);

    blocked = false;
    refresh.retryMissed();
    await Future<void>.delayed(Duration.zero);
    expect(fetches, 1);

    refresh.retryMissed();
    expect(fetches, 1);
  });
}
