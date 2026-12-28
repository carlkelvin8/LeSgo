import 'package:flutter/widgets.dart';

/// Height of the order sheet over the tracking map. It grows by the system
/// navigation bar, which would otherwise cover the order's status.
double trackingSheetHeight(BuildContext context, {required bool expanded}) {
  final screen = MediaQuery.sizeOf(context).height;
  final height = expanded
      ? (screen * 0.8).clamp(440.0, 640.0)
      : (screen * 0.28).clamp(160.0, 280.0);
  return height + MediaQuery.viewPaddingOf(context).bottom;
}

EdgeInsets trackingSheetPadding(BuildContext context, double all) =>
    EdgeInsets.all(all) +
    EdgeInsets.only(bottom: MediaQuery.viewPaddingOf(context).bottom);
