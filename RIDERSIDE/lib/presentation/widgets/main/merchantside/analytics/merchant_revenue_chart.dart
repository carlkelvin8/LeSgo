import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../../core/utils/app_localization.dart';
import '../../../../../core/utils/dark_aware_colors.dart';
import '../../../../../core/utils/merchant_format_utils.dart';
import '../../../../../core/utils/merchant_order_amount_utils.dart';
import '../../../../provider/main/merchantside/merchant_analytics_provider.dart';
import '../../../common/merchant_icons.dart';
import 'merchant_insight_card.dart';

const _kPlotHeight = 100.0;
const _kHeadroom = 28.0;
const _kLabelHeight = 22.0;

/// Revenue bar chart for the selected analytics period: a glowing peak bar
/// with its value, dashed average line, soft gridlines and a summary footer.
/// Everything is computed from the analytics summary; nothing is invented.
class MerchantRevenueChart extends ConsumerWidget {
  const MerchantRevenueChart({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final analyticsAsync = ref.watch(merchantAnalyticsSummaryProvider);
    final period = ref.watch(merchantAnalyticsPeriodProvider);

    return analyticsAsync.when(
      loading: () => const SizedBox(
        height: 200,
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      ),
      error: (_, _) => const SizedBox.shrink(),
      data: (summary) {
        if (summary.trend.isEmpty) return const SizedBox.shrink();
        return _RevenueCard(summary: summary, period: period);
      },
    );
  }
}

String _compactPeso(double v) {
  final s = MerchantFormatUtils.formatPesoAmount(v);
  return '₱${s.endsWith('.00') ? s.substring(0, s.length - 3) : s}';
}

class _RevenueCard extends StatelessWidget {
  final MerchantAnalyticsSummary summary;
  final MerchantEarningsPeriod period;

  const _RevenueCard({required this.summary, required this.period});

  String? _avgUnit() {
    switch (period) {
      case MerchantEarningsPeriod.today:
        return 'hour';
      case MerchantEarningsPeriod.week:
      case MerchantEarningsPeriod.month:
        return 'day';
      case MerchantEarningsPeriod.all:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final trend = summary.trend;
    final dark = context.isDarkUI;
    final accent = context.acc(const Color(0xFF6B2FB0));
    final avg = summary.totalRevenue / trend.length;
    final unit = _avgUnit();

    final shown = trend.length > 14 ? _downsample(trend, 14) : trend;
    var peakIndex = -1;
    var peak = 0.0;
    for (var i = 0; i < shown.length; i++) {
      if (shown[i].revenue > peak) {
        peak = shown[i].revenue;
        peakIndex = i;
      }
    }
    final peakLabel = peakIndex >= 0 ? shown[peakIndex].label : '';

    return MerchantInsightCard(
      icon: MerchantIcons.barChart,
      tileColor: context.surf(const Color(0xFFF1EBFA)),
      iconColor: accent,
      title: context.tr('Revenue Trend'),
      subtitle: context.tr('Sales over time'),
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: context.surf(const Color(0xFFF1EBFA)),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          context.tr(period.label),
          style: TextStyle(
            fontFamily: 'TT Fors',
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: accent,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 14),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              formatMerchantPeso(summary.totalRevenue),
              style: TextStyle(
                fontFamily: 'TT Fors',
                fontSize: 28,
                height: 1.1,
                fontWeight: FontWeight.w800,
                color: context.txt(const Color(0xFF1F1B24)),
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            unit == null || peak <= 0
                ? context.tr('total sales')
                : '${context.tr('total sales')} · ${context.tr('avg')} '
                      '${_compactPeso(avg)}/${context.tr(unit)}',
            style: TextStyle(
              fontFamily: 'TT Fors',
              fontSize: 12,
              color: context.sub(const Color(0xFF918A98)),
            ),
          ),
          const SizedBox(height: 12),
          Semantics(
            label:
                '${context.tr('Revenue Trend')}, ${formatMerchantPeso(summary.totalRevenue)}',
            child: ExcludeSemantics(
              child: _Bars(
                trend: shown,
                peakIndex: peakIndex,
                peak: peak,
                avg: unit == null ? 0 : avg,
                dark: dark,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.only(top: 12),
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: context.brd(const Color(0xFFECEAF0)),
                  width: 0.6,
                ),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: peakLabel.isNotEmpty
                      ? _Fact(context.tr('Best day'), peakLabel)
                      : _Fact(
                          context.tr('Peak sales'),
                          peak > 0 ? _compactPeso(peak) : '—',
                        ),
                ),
                Container(
                  width: 0.6,
                  height: 30,
                  color: context.brd(const Color(0xFFECEAF0)),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 14),
                    child: _Fact(context.tr('Orders'), '${summary.totalOrders}'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static List<MerchantTrendPoint> _downsample(
    List<MerchantTrendPoint> data,
    int target,
  ) {
    final step = data.length / target;
    return [for (var i = 0; i < target; i++) data[(i * step).floor()]];
  }
}

class _Fact extends StatelessWidget {
  final String label;
  final String value;
  const _Fact(this.label, this.value);

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontFamily: 'TT Fors',
          fontSize: 11.5,
          color: context.sub(const Color(0xFF918A98)),
        ),
      ),
      const SizedBox(height: 2),
      Text(
        value,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontFamily: 'TT Fors',
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: context.txt(const Color(0xFF1F1B24)),
        ),
      ),
    ],
  );
}

class _Bars extends StatelessWidget {
  final List<MerchantTrendPoint> trend;
  final int peakIndex;
  final double peak;
  final double avg;
  final bool dark;

  const _Bars({
    required this.trend,
    required this.peakIndex,
    required this.peak,
    required this.avg,
    required this.dark,
  });

  @override
  Widget build(BuildContext context) {
    final gap = trend.length > 10 ? 3.0 : 9.0;
    final stub = context.surf(const Color(0xFFEFE9F7));
    final grid = context.brd(const Color(0xFFECEAF0));
    final accent = context.acc(const Color(0xFF6B2FB0));
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: reduce ? 1 : 0, end: 1),
      duration: const Duration(milliseconds: 550),
      curve: Curves.easeOutCubic,
      builder: (context, t, _) {
        final bars = <Widget>[];
        for (var i = 0; i < trend.length; i++) {
          final p = trend[i];
          final isPeak = i == peakIndex;
          final h = p.revenue <= 0 || peak <= 0
              ? 6.0
              : (p.revenue / peak * _kPlotHeight).clamp(10.0, _kPlotHeight);
          bars.add(
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: gap / 2),
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.bottomCenter,
                  children: [
                    Container(
                      height: h * t,
                      decoration: BoxDecoration(
                        gradient: isPeak
                            ? const LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Color(0xFFA365E0), Color(0xFF6B2FB0)],
                              )
                            : null,
                        color: isPeak ? null : stub,
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(isPeak ? 9 : 7),
                          bottom: const Radius.circular(4),
                        ),
                        boxShadow: isPeak
                            ? [
                                BoxShadow(
                                  color: const Color(0xFF8B3FC8)
                                      .withValues(alpha: dark ? 0.6 : 0.45),
                                  blurRadius: 16,
                                ),
                              ]
                            : null,
                      ),
                    ),
                    if (isPeak && t > .9)
                      Positioned(
                        bottom: h + 6,
                        child: UnconstrainedBox(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: dark
                                  ? const Color(0xFFF4F0FA)
                                  : const Color(0xFF1F1B24),
                              borderRadius: BorderRadius.circular(7),
                            ),
                            child: Text(
                              _compactPeso(p.revenue),
                              maxLines: 1,
                              softWrap: false,
                              style: TextStyle(
                                fontFamily: 'TT Fors',
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: dark
                                    ? const Color(0xFF1F1B24)
                                    : Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        }

        return SizedBox(
          height: _kHeadroom + _kPlotHeight + _kLabelHeight,
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _GridPainter(
                    grid: grid,
                    avg: peak > 0 && avg > 0
                        ? (avg / peak * _kPlotHeight).clamp(0.0, _kPlotHeight)
                        : null,
                    avgColor: accent,
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: _kHeadroom,
                height: _kPlotHeight,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: bars,
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: _kHeadroom + _kPlotHeight + 6,
                child: Row(
                  children: [
                    for (var i = 0; i < trend.length; i++)
                      Expanded(
                        child: Text(
                          trend[i].label,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.clip,
                          softWrap: false,
                          style: TextStyle(
                            fontFamily: 'TT Fors',
                            fontSize: 11,
                            fontWeight: i == peakIndex
                                ? FontWeight.w700
                                : FontWeight.w400,
                            color: i == peakIndex
                                ? accent
                                : context.sub(const Color(0xFF918A98)),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _GridPainter extends CustomPainter {
  final Color grid;
  final Color avgColor;
  final double? avg;
  const _GridPainter({required this.grid, required this.avgColor, this.avg});

  void _dashed(Canvas c, double y, double w, Paint p) {
    for (double x = 0; x < w; x += 7) {
      c.drawLine(Offset(x, y), Offset((x + 4).clamp(0, w), y), p);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    const base = _kHeadroom + _kPlotHeight;
    final gp = Paint()
      ..color = grid
      ..strokeWidth = 1;
    _dashed(canvas, base - _kPlotHeight, size.width, gp);
    _dashed(canvas, base - _kPlotHeight / 2, size.width, gp);
    canvas.drawLine(Offset(0, base), Offset(size.width, base), gp);
    if (avg != null) {
      final ap = Paint()
        ..color = avgColor.withValues(alpha: .7)
        ..strokeWidth = 1.5;
      _dashed(canvas, base - avg!, size.width, ap);
    }
  }

  @override
  bool shouldRepaint(covariant _GridPainter old) =>
      old.grid != grid || old.avg != avg || old.avgColor != avgColor;
}
