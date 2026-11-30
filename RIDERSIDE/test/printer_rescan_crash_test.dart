import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lezgo_rider/core/services/printer_service.dart';
import 'package:lezgo_rider/presentation/provider/main/merchantside/printer_settings_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stands in for Android: permissions, Bluetooth and paired devices.
class _FakePlatform extends PrinterPlatform {
  _FakePlatform({
    Map<Permission, PermissionStatus>? statuses,
    this.answer = PermissionStatus.granted,
    this.enabled = true,
  }) : statuses = statuses ?? {};

  final Map<Permission, PermissionStatus> statuses;

  /// What the merchant taps in the permission dialog.
  PermissionStatus answer;
  bool enabled;
  bool allowEnable = true;

  int dialogs = 0;
  int enablePrompts = 0;
  int bondedReads = 0;
  Completer<void>? dialogGate;

  @override
  bool get isAndroid => true;

  @override
  Future<PermissionStatus> status(Permission p) async =>
      statuses[p] ?? PermissionStatus.denied;

  @override
  Future<Map<Permission, PermissionStatus>> request(List<Permission> ps) async {
    dialogs++;
    if (dialogGate != null) await dialogGate!.future;
    for (final p in ps) {
      statuses[p] = answer;
    }
    return {for (final p in ps) p: answer};
  }

  @override
  Future<bool> isEnabled() async => enabled;

  @override
  Future<bool> requestEnable() async {
    enablePrompts++;
    enabled = allowEnable;
    return allowEnable;
  }

  @override
  Future<List<PrinterDevice>> bondedDevices() async {
    // On a real phone this is the call that crashed the app without the
    // Nearby devices permission.
    if (statuses[Permission.bluetoothConnect] != PermissionStatus.granted) {
      throw StateError('SecurityException: BLUETOOTH_CONNECT not granted');
    }
    bondedReads++;
    return [PrinterDevice(name: 'POS-58 Printer', address: '00:11:22:33:44:55')];
  }

  @override
  Future<void> openSettings() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakePlatform fake;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    fake = _FakePlatform();
    PrinterService.platform = fake;
  });

  tearDown(() => PrinterService.platform = const PrinterPlatform());

  test('scan asks for Nearby devices first and only then reads paired printers', () async {
    final devices = await PrinterService().getAllBondedDevices();
    expect(devices.single.name, 'POS-58 Printer');
    expect(fake.dialogs, 1);
    expect(fake.statuses[Permission.bluetoothConnect], PermissionStatus.granted);
  });

  test('refused permission is a message, never a call that crashes', () async {
    fake.answer = PermissionStatus.denied;
    await expectLater(
      PrinterService().getAllBondedDevices(),
      throwsA(isA<PrinterUnavailableException>()
          .having((e) => e.openSettings, 'openSettings', isFalse)
          .having((e) => e.message, 'message', contains('Nearby devices'))),
    );
    expect(fake.bondedReads, 0);

    fake.answer = PermissionStatus.permanentlyDenied;
    await expectLater(
      PrinterService().getAllBondedDevices(),
      throwsA(isA<PrinterUnavailableException>()
          .having((e) => e.openSettings, 'openSettings', isTrue)),
    );
    expect(fake.bondedReads, 0);
  });

  test('tapping Rescan again while it runs makes one dialog and one read', () async {
    fake.dialogGate = Completer<void>();
    final first = PrinterService().getAllBondedDevices();
    final second = PrinterService().getAllBondedDevices();
    final third = PrinterService().getAllBondedDevices();
    fake.dialogGate!.complete();
    final results = await Future.wait([first, second, third]);

    expect(results.every((r) => r.length == 1), isTrue);
    expect(fake.dialogs, 1);
    expect(fake.bondedReads, 1);
  });

  test('Bluetooth off: asks to turn it on once, explains when refused', () async {
    fake.statuses.addAll({
      Permission.bluetoothConnect: PermissionStatus.granted,
      Permission.bluetoothScan: PermissionStatus.granted,
      Permission.locationWhenInUse: PermissionStatus.granted,
    });
    fake
      ..enabled = false
      ..allowEnable = false;

    await expectLater(
      PrinterService().getAllBondedDevices(),
      throwsA(isA<PrinterUnavailableException>()
          .having((e) => e.message, 'message', contains('Turn on Bluetooth'))),
    );
    expect(fake.enablePrompts, 1);
    expect(fake.dialogs, 0, reason: 'already granted, no dialog');
  });

  test('background reconnect never shows a dialog and never touches Bluetooth without permission', () async {
    final ok = await PrinterService().connectQuietly('00:11:22:33:44:55');
    expect(ok, isFalse);
    expect(fake.dialogs, 0);
    expect(fake.enablePrompts, 0);
  });

  test('settings screen state: refused permission shows the reason and Open Settings', () async {
    fake.answer = PermissionStatus.permanentlyDenied;
    final notifier = PrinterSettingsNotifier(printer: PrinterService());
    addTearDown(notifier.dispose);

    await notifier.scanDevices();
    expect(notifier.state.isScanning, isFalse);
    expect(notifier.state.hasScanned, isTrue);
    expect(notifier.state.lastError, contains('Settings'));
    expect(notifier.state.needsPermissionSettings, isTrue);

    // Allowed in Settings, back in the app: Rescan works and clears the error.
    fake.answer = PermissionStatus.granted;
    fake.statuses.clear();
    await notifier.scanDevices();
    expect(notifier.state.lastError, isNull);
    expect(notifier.state.needsPermissionSettings, isFalse);
    expect(notifier.state.discoveredDevices.single.address, '00:11:22:33:44:55');
  });
}
