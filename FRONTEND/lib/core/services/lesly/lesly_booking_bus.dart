import 'package:flutter/foundation.dart';

/// Lets Lesly press "Book" on the booking screen that is open.
///
/// A booking screen registers itself while it is on screen. The customer still
/// pins the addresses and checks the fare there; when they then tell Lesly
/// "book now", Lesly calls the same handler the Book button calls, so every
/// validation and payment step of that screen still runs.
class LeslyBookingTarget {
  const LeslyBookingTarget({
    required this.service,
    required this.book,
    this.readiness,
    this.confirmOnScreen = false,
  });

  /// Customer-facing service name, e.g. "LesRide".
  final String service;

  /// Same work as tapping the screen's Book button.
  final Future<void> Function() book;

  /// Null when the screen can be booked; otherwise what is still missing,
  /// e.g. "Pin your drop-off first."
  final String? Function()? readiness;

  /// True when [book] opens a summary that the customer still has to confirm
  /// with a tap, so nothing is booked yet when Lesly presses Book.
  final bool confirmOnScreen;
}

class LeslyBookingBus {
  LeslyBookingBus._();

  static final LeslyBookingBus instance = LeslyBookingBus._();

  final ValueNotifier<LeslyBookingTarget?> current = ValueNotifier(null);

  void register(LeslyBookingTarget target) => current.value = target;

  /// Only clears the registration if [target] is still the active one, so a
  /// screen being disposed after the next one opened does not remove it.
  void unregister(LeslyBookingTarget target) {
    if (identical(current.value, target)) current.value = null;
  }

  LeslyBookingTarget? get active => current.value;
}
