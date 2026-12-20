import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bluetooth_serial/flutter_bluetooth_serial.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../../data/data_source/dto/merchant/order_dto.dart';
import '../utils/merchant_order_amount_utils.dart';
import 'esc_pos_utils.dart';

class PrinterDevice {
  final String name;
  final String address;

  PrinterDevice({required this.name, required this.address});
}

/// Why the printer cannot be used right now, in words for the merchant.
class PrinterUnavailableException implements Exception {
  const PrinterUnavailableException(this.message, {this.openSettings = false});

  final String message;

  /// The merchant has to allow a permission in the phone's Settings.
  final bool openSettings;

  @override
  String toString() => message;
}

/// Platform calls the printer needs. Replaced in tests.
///
/// flutter_bluetooth_serial 0.4.0 predates Android 12: it reads paired devices
/// and starts "turn on Bluetooth" without checking the Nearby devices
/// (BLUETOOTH_CONNECT) permission, so the native SecurityException closes the
/// whole app. Every call below is therefore made only after
/// [PrinterService] has the runtime permissions.
class PrinterPlatform {
  const PrinterPlatform();

  bool get isAndroid => defaultTargetPlatform == TargetPlatform.android;

  Future<Map<Permission, PermissionStatus>> request(List<Permission> permissions) =>
      permissions.request();

  Future<PermissionStatus> status(Permission permission) => permission.status;

  Future<bool> isEnabled() async =>
      (await FlutterBluetoothSerial.instance.isEnabled) == true;

  Future<bool> requestEnable() async =>
      (await FlutterBluetoothSerial.instance.requestEnable()) == true;

  Future<List<PrinterDevice>> bondedDevices() async {
    final bonded = await FlutterBluetoothSerial.instance.getBondedDevices();
    return [
      for (final d in bonded)
        PrinterDevice(name: d.name ?? 'Unknown', address: d.address),
    ];
  }

  Future<void> openSettings() => openAppSettings();
}

class PrinterService {
  static final PrinterService _instance = PrinterService._();
  factory PrinterService() => _instance;
  PrinterService._();

  /// Swap for a fake in tests.
  @visibleForTesting
  static PrinterPlatform platform = const PrinterPlatform();

  BluetoothConnection? _activeConnection;
  StreamSubscription<Uint8List>? _inputSubscription;
  String? _connectedAddress;
  bool _isConnecting = false;

  /// One permission dialog / enable prompt at a time: a second tap on
  /// Rescan while the first is still open made the plugin answer the same
  /// request twice, which is another native crash.
  Future<void>? _permissionRequest;
  Future<bool>? _enableRequest;
  Future<List<PrinterDevice>>? _scan;

  bool get isConnected => _activeConnection != null;

  String? get connectedAddress => _connectedAddress;

  /// Nearby devices (connect + scan) for Android 12+, and location, which the
  /// plugin itself demands before it lists paired devices. On Android 11 and
  /// older the Bluetooth ones are granted at install.
  static const List<Permission> _scanPermissions = [
    Permission.bluetoothConnect,
    Permission.bluetoothScan,
    Permission.locationWhenInUse,
  ];
  static const List<Permission> _connectPermissions = [Permission.bluetoothConnect];

  void _requireAndroid() {
    if (!platform.isAndroid) {
      throw const PrinterUnavailableException(
        'Bluetooth receipt printers work on Android devices only.',
      );
    }
  }

  /// Asks for the permissions (once at a time) and throws if any is refused.
  Future<void> _ensurePermissions(List<Permission> permissions) async {
    _requireAndroid();
    final pending = _permissionRequest;
    if (pending != null) {
      await pending;
    } else {
      final request = _askPermissions(permissions);
      _permissionRequest = request;
      try {
        await request;
      } finally {
        _permissionRequest = null;
      }
      return;
    }
    // Another caller just asked: check the outcome for our own list.
    await _checkPermissions(permissions);
  }

  Future<void> _askPermissions(List<Permission> permissions) async {
    final missing = <Permission>[];
    for (final p in permissions) {
      if (!(await platform.status(p)).isGranted) missing.add(p);
    }
    if (missing.isEmpty) return;
    final results = await platform.request(missing);
    _throwIfRefused(results);
  }

  Future<void> _checkPermissions(List<Permission> permissions) async {
    final results = <Permission, PermissionStatus>{
      for (final p in permissions) p: await platform.status(p),
    };
    _throwIfRefused(results);
  }

  static void _throwIfRefused(Map<Permission, PermissionStatus> results) {
    final refused = results.entries.where((e) => !e.value.isGranted).toList();
    if (refused.isEmpty) return;
    final forever = refused.any((e) => e.value.isPermanentlyDenied || e.value.isRestricted);
    final needsLocation = refused.any((e) => e.key == Permission.locationWhenInUse);
    final what = needsLocation && refused.length == 1
        ? 'Location'
        : 'Nearby devices';
    throw PrinterUnavailableException(
      forever
          ? 'Allow "$what" for LeSgo in Settings to find and use your printer.'
          : 'Allow "$what" so LeSgo can find and use your printer.',
      openSettings: forever,
    );
  }

  /// True when every permission is already granted. Never shows a dialog, for
  /// background work like auto-print.
  Future<bool> _hasPermissions(List<Permission> permissions) async {
    if (!platform.isAndroid) return false;
    try {
      for (final p in permissions) {
        if (!(await platform.status(p)).isGranted) return false;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _ensureBluetoothEnabled() async {
    if (await platform.isEnabled()) return;
    final enabling = _enableRequest ??= platform.requestEnable().whenComplete(
      () => _enableRequest = null,
    );
    if (!await enabling) {
      throw const PrinterUnavailableException(
        'Turn on Bluetooth to find your printer.',
      );
    }
  }

  /// Paired Bluetooth devices. Throws [PrinterUnavailableException] with a
  /// reason the merchant can act on; never lets the plugin crash the app.
  Future<List<PrinterDevice>> getAllBondedDevices() {
    // A second Rescan while one is running joins it instead of starting a
    // parallel one.
    return _scan ??= _loadBonded().whenComplete(() => _scan = null);
  }

  Future<List<PrinterDevice>> _loadBonded() async {
    await _ensurePermissions(_scanPermissions);
    await _ensureBluetoothEnabled();
    try {
      return await platform.bondedDevices();
    } on PrinterUnavailableException {
      rethrow;
    } catch (e) {
      debugPrint('Get bonded devices error: $e');
      throw const PrinterUnavailableException(
        'Could not read paired Bluetooth devices. Try again.',
      );
    }
  }

  /// Only the devices whose names look like receipt printers.
  Future<List<PrinterDevice>> discoverPrinters() async {
    final all = await getAllBondedDevices();
    const hints = ['printer', 'thermal', 'pos', 'receipt', '58mm', '80mm'];
    return all
        .where((d) => hints.any(d.name.toLowerCase().contains))
        .toList();
  }

  Future<void> openPermissionSettings() => platform.openSettings();

  /// Connects after asking for permission (used when the merchant taps).
  /// Throws [PrinterUnavailableException] when the phone does not allow it.
  Future<bool> connect(String address) async {
    if (isConnected && _connectedAddress == address) return true;
    await _ensurePermissions(_connectPermissions);
    await _ensureBluetoothEnabled();
    return _connect(address);
  }

  /// Reconnects only if everything is already allowed and Bluetooth is on:
  /// background work (startup, resume, auto-print) must never pop a dialog.
  Future<bool> connectQuietly(String address) async {
    if (isConnected && _connectedAddress == address) return true;
    if (!await _hasPermissions(_connectPermissions)) return false;
    try {
      if (!await platform.isEnabled()) return false;
    } catch (_) {
      return false;
    }
    return _connect(address);
  }

  Future<bool> _connect(String address) async {
    if (_isConnecting) return false;
    _isConnecting = true;
    try {
      await disconnect();
      final connection = await BluetoothConnection.toAddress(address);
      _activeConnection = connection;
      _connectedAddress = address;
      _inputSubscription = connection.input?.listen(
        null,
        onDone: () {
          debugPrint('Printer Bluetooth connection closed');
          _inputSubscription = null;
          _activeConnection = null;
          _connectedAddress = null;
        },
        onError: (Object error) {
          debugPrint('Printer Bluetooth input error: $error');
          _teardown();
        },
      );
      return true;
    } catch (e) {
      debugPrint('Printer connect error: $e');
      await _teardown();
      return false;
    } finally {
      _isConnecting = false;
    }
  }

  Future<bool> ensureConnected(String address) => connectQuietly(address);

  Future<void> _teardown() async {
    try {
      await _inputSubscription?.cancel();
    } catch (_) {}
    _inputSubscription = null;
    final connection = _activeConnection;
    _activeConnection = null;
    _connectedAddress = null;
    if (connection != null) {
      try {
        await connection.close();
      } catch (_) {}
    }
  }

  Future<void> disconnect() async {
    await _teardown();
  }

  Future<bool> printBytes(List<int> bytes) async {
    if (_activeConnection == null) return false;
    try {
      _activeConnection!.output.add(Uint8List.fromList(bytes));
      await _activeConnection!.output.allSent;
      return true;
    } catch (e) {
      debugPrint('Printer write error: $e');
      await _teardown();
      return false;
    }
  }

  Future<bool> printTestReceipt() async {
    final now = DateTime.now();
    final bytes = EscPosUtils.buildReceipt(
      storeName: 'LeSgo TEST',
      orderRef: 'TEST-001',
      date: now,
      itemLines: [
        'Item 1                     ₱10',
        'Item 2                     ₱20',
        'Item 3                     ₱30',
      ],
      totalLabel: 'TOTAL',
      totalAmount: '₱60.00',
      footerLines: [
        'Thank you!',
        'This is a test print',
      ],
    );
    return printBytes(bytes);
  }

  Future<bool> printOrder(OrderDto order, String storeName) async {
    final items = order.orderItems ?? [];
    final itemLines = <String>[];
    for (final item in items) {
      final qty = item.quantity;
      final name = item.itemName.length > 20
          ? '${item.itemName.substring(0, 20)}..'
          : item.itemName;
      final price = MerchantOrderAmountUtils.lineTotal(item);
      final line = '$name x$qty       ₱${price.toStringAsFixed(2)}';
      itemLines.add(line);
    }

    final now = DateTime.tryParse(order.createdAt) ?? DateTime.now();

    final bytes = EscPosUtils.buildReceipt(
      storeName: storeName,
      orderRef: order.referenceNumber ?? '#${order.id}',
      date: now,
      customer: order.user?.name,
      itemLines: itemLines,
      totalLabel: 'TOTAL',
      totalAmount: '₱${order.totalFare?.toStringAsFixed(2) ?? '0.00'}',
      footerLines: [
        'Thank you for your order!',
        'Please wait for rider assignment',
      ],
    );
    return printBytes(bytes);
  }

  void dispose() {
    disconnect();
  }
}
