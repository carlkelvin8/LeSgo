import 'package:flutter/material.dart';

import '../../../core/di/injection.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/data_source/review_remote_datasource.dart';
import 'rating_dialog.dart';

/// Lets the customer rate a completed order once, wherever that order is shown.
class RateOrderCard extends StatefulWidget {
  const RateOrderCard({super.key, required this.orderId});

  final int orderId;

  @override
  State<RateOrderCard> createState() => _RateOrderCardState();
}

class _RateOrderCardState extends State<RateOrderCard> {
  /// Null until the server says whether this order was rated before.
  bool? _rated;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final rated = await getIt<ReviewRemoteDataSource>().isOrderReviewed(
      widget.orderId,
    );
    if (mounted) setState(() => _rated = rated);
  }

  Future<void> _rate() async {
    final submitted = await showRatingDialog(
      context: context,
      title: 'Rate your order',
      subtitle: 'How was your rider and the service?',
      reviewableType: 'order',
      reviewableId: widget.orderId,
    );
    if (submitted == true && mounted) setState(() => _rated = true);
  }

  @override
  Widget build(BuildContext context) {
    if (_rated == null) return const SizedBox.shrink();
    final accent = AppColors.accent(context, const Color(0xFF5F2D82));

    if (_rated!) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.star, size: 20, color: Color(0xFFFFA000)),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'Thank you for your rating',
                style: TextStyle(
                  fontFamily: 'TT Fors',
                  fontSize: 14,
                  color: AppColors.foreground(context, Colors.black87),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: _rate,
        icon: const Icon(Icons.star_border, size: 22),
        label: const Text('Rate your order'),
        style: OutlinedButton.styleFrom(
          foregroundColor: accent,
          minimumSize: const Size.fromHeight(48),
          side: BorderSide(color: accent),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(
            fontFamily: 'TT Fors',
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
