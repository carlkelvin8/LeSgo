import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lezgo_rider/core/services/secure_storage_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Map<String, String> disk;
  late int reads;
  Completer<void>? holdRead;

  setUp(() {
    disk = {};
    reads = 0;
    holdRead = null;
    SecureStorageService.resetCache();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final args = (call.arguments as Map).cast<String, dynamic>();
          final key = args['key'] as String?;
          switch (call.method) {
            case 'read':
              reads++;
              // The value is taken now; a held read delivers it late.
              final value = disk[key];
              await holdRead?.future;
              return value;
            case 'write':
              disk[key!] = args['value'] as String;
            case 'delete':
              disk.remove(key);
            case 'deleteAll':
              disk.clear();
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    SecureStorageService.resetCache();
  });

  Future<void> signIn(String token) => SecureStorageService.saveToken(
    token: token,
    expiresAt: DateTime.now().add(const Duration(days: 1)),
    refreshToken: 'refresh-$token',
  );

  test('a request after the first reads the session from memory', () async {
    await signIn('one');
    expect(await SecureStorageService.getToken(), 'one');
    expect(await SecureStorageService.getRefreshToken(), 'refresh-one');
    reads = 0;

    for (var i = 0; i < 5; i++) {
      expect(await SecureStorageService.getToken(), 'one');
      expect(await SecureStorageService.getRefreshToken(), 'refresh-one');
    }

    expect(reads, 0);
  });

  test('a new session replaces the remembered one', () async {
    await signIn('one');
    await SecureStorageService.getToken();
    await SecureStorageService.getRefreshToken();

    await signIn('two');

    expect(await SecureStorageService.getToken(), 'two');
    expect(await SecureStorageService.getRefreshToken(), 'refresh-two');
  });

  test('signing out forgets the session', () async {
    for (final signOut in [
      SecureStorageService.clearAuth,
      SecureStorageService.clearAll,
    ]) {
      await signIn('one');
      await SecureStorageService.getToken();
      await SecureStorageService.getRefreshToken();

      await signOut();

      expect(await SecureStorageService.getToken(), isNull);
      expect(await SecureStorageService.getRefreshToken(), isNull);
    }
  });

  test('a read overtaken by a new session is not remembered', () async {
    await signIn('one');
    holdRead = Completer<void>();
    final late = SecureStorageService.getRefreshToken();
    await Future<void>.delayed(Duration.zero);

    await signIn('two');
    holdRead!.complete();
    await late;

    expect(await SecureStorageService.getRefreshToken(), 'refresh-two');
  });
}
