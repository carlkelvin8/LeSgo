import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'fcm_service.dart';
import 'order_sound_alert_service.dart';

/// Rings and shows a banner when a new order reaches the merchant.
class MerchantOrderAlertService {
  MerchantOrderAlertService._();

  /// Shows the banner; replaced in tests.
  @visibleForTesting
  static Future<void> Function({required String title, required String body, String? payload})
      showBanner = FcmService.instance.showOrderAlertNotification;

  /// Returns once the banner is up; the alarm keeps ringing until the
  /// merchant opens their orders. Whether it rings is the merchant's saved
  /// sound setting, read by [OrderSoundAlertService].
  static Future<void> alertNewOrder({required String orderRef}) async {
    // Alarm first: it must ring even when the banner can't be shown
    // (notifications turned off for the app).
    unawaited(OrderSoundAlertService().playOrderAlert().catchError((Object _) async {
      // The alarm could not start; at least make the system alert sound.
      try {
        await SystemSound.play(SystemSoundType.alert);
      } catch (_) {}
    }));

    await showBanner(
      title: 'New Order!',
      body: '$orderRef is waiting for your acceptance.',
      payload: 'merchant_order',
    );
  }

  /// Stop the ringing.
  static Future<void> acknowledgeOrderAlert() =>
      OrderSoundAlertService().acknowledgeOrderAlert();
}
