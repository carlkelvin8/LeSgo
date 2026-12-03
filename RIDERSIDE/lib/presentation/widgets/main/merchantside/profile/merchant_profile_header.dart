import '../../../../provider/auth/rider_auth_provider.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../../../core/utils/media_url_utils.dart';
import '../../../../provider/main/merchantside/merchant_profile_provider.dart';
import '../../../../screens/main/merchantside/merchant_edit_information_screen.dart';
import '../../../../../core/utils/app_localization.dart';
import '../../../common/merchant_icons.dart';
import 'ios/merchant_ios_widgets.dart';

/// Violet profile card: logo or initials, store name, category pill, contact
/// details and (for owners) an edit button.
class MerchantProfileHeader extends ConsumerWidget {
  const MerchantProfileHeader({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileAsync = ref.watch(merchantProfileProvider);
    final user = ref.watch(riderAuthProvider).user;

    return profileAsync.when(
      loading: () => const SizedBox(height: 190),
      error: (_, _) => const SizedBox(height: 190),
      data: (profile) {
        if (profile == null) return const SizedBox(height: 190);

        // Fall back to the registration data when the store profile has none.
        final phone = (profile.supportPhone ?? '').isNotEmpty
            ? profile.supportPhone!
            : (user?.phone ?? '');
        final email = (profile.supportEmail ?? '').isNotEmpty
            ? profile.supportEmail!
            : (user?.email ?? '');
        final category = (profile.category ?? '').trim();
        final canEdit = user?.isStaff != true;
        final logo = MediaUrlUtils.resolve(profile.logoUrl);

        return _GlowCard(
          child: Column(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _Avatar(name: profile.name, logoUrl: logo),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          profile.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'TT Fors',
                            fontSize: 24,
                            height: 1.15,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        if (category.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          _CategoryPill(label: _capitalize(category)),
                        ],
                      ],
                    ),
                  ),
                  if (canEdit) ...[
                    const SizedBox(width: 10),
                    Tooltip(
                      message: context.tr('Edit Information'),
                      child: Material(
                        color: Colors.white.withValues(alpha: 0.18),
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const MerchantEditInformationScreen(),
                            ),
                          ),
                          child: const SizedBox(
                            width: 44,
                            height: 44,
                            child: Center(
                              child: MerchantIcon(
                                MerchantIcons.edit,
                                size: 20,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              if (phone.isNotEmpty || email.isNotEmpty) ...[
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.20),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    children: [
                      if (phone.isNotEmpty)
                        _ContactRow(icon: MerchantIcons.phone, text: phone),
                      if (phone.isNotEmpty && email.isNotEmpty)
                        Divider(
                          height: 1,
                          thickness: 0.6,
                          color: Colors.white.withValues(alpha: 0.18),
                        ),
                      if (email.isNotEmpty)
                        _ContactRow(icon: MerchantIcons.mail, text: email),
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  static String _capitalize(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1).toLowerCase();
}

class _Avatar extends StatelessWidget {
  final String name;
  final String? logoUrl;
  const _Avatar({required this.name, required this.logoUrl});

  @override
  Widget build(BuildContext context) {
    final initials = name
        .split(' ')
        .where((w) => w.isNotEmpty)
        .take(2)
        .map((w) => w[0])
        .join()
        .toUpperCase();
    final fallback = Center(
      child: Text(
        initials,
        style: const TextStyle(
          fontFamily: 'TT Fors',
          fontSize: 30,
          fontWeight: FontWeight.w900,
          color: kMerchantProfilePurple,
        ),
      ),
    );
    return Container(
      width: 72,
      height: 72,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: logoUrl == null
          ? fallback
          : Image.network(
              logoUrl!,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}

class _CategoryPill extends StatelessWidget {
  final String label;
  const _CategoryPill({required this.label});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const MerchantIcon(MerchantIcons.store, size: 15, color: Colors.white),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: 'TT Fors',
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ),
      ],
    ),
  );
}

class _ContactRow extends StatelessWidget {
  final MerchantIconData icon;
  final String text;
  const _ContactRow({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 46),
    child: Row(
      children: [
        MerchantIcon(icon, size: 18, color: Colors.white.withValues(alpha: 0.8)),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: 'TT Fors',
              fontSize: 15,
              fontWeight: FontWeight.w500,
              color: Colors.white,
            ),
          ),
        ),
      ],
    ),
  );
}

/// Violet card with the same living glow as the LesPay balance card: a slow
/// drifting light orb, a light sweep, faint rings, floating specks and a pulsing
/// purple halo. Animation stops when the system asks to reduce motion.
class _GlowCard extends StatefulWidget {
  final Widget child;
  const _GlowCard({required this.child});

  @override
  State<_GlowCard> createState() => _GlowCardState();
}

class _GlowCardState extends State<_GlowCard> with TickerProviderStateMixin {
  late final AnimationController _bg = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 5),
  );
  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  );
  bool _animating = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduce && _animating) {
      _bg.stop();
      _sweep.stop();
      _animating = false;
    } else if (!reduce && !_animating) {
      _bg.repeat(reverse: true);
      _sweep.repeat();
      _animating = true;
    }
  }

  @override
  void dispose() {
    _bg.dispose();
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_bg, _sweep]),
      builder: (_, child) => Container(
        width: double.infinity,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF8B3FC8)
                  .withValues(alpha: .38 + .14 * _bg.value),
              blurRadius: 26 + 8 * _bg.value,
              offset: const Offset(0, 10),
              spreadRadius: -4,
            ),
            BoxShadow(
              color: const Color(0xFFAA55EE)
                  .withValues(alpha: .16 + .10 * _bg.value),
              blurRadius: 40,
              spreadRadius: 1,
            ),
          ],
        ),
        child: CustomPaint(
          painter: _GlowPainter(t: _bg.value, sweep: _sweep.value),
          child: Padding(padding: const EdgeInsets.all(16), child: child),
        ),
      ),
      child: widget.child,
    );
  }
}

class _GlowPainter extends CustomPainter {
  final double t;
  final double sweep;
  const _GlowPainter({required this.t, required this.sweep});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF8B3FC8), Color(0xFF5A1E88), Color(0xFF2A0850)],
          stops: [0.0, 0.45, 1.0],
        ).createShader(rect),
    );
    // Drifting light orb.
    final orbX = size.width * (.55 + .30 * t);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          colors: [
            const Color(0xFFAA55EE).withValues(alpha: .34),
            Colors.transparent,
          ],
        ).createShader(
          Rect.fromCircle(
            center: Offset(orbX, -size.height * .10),
            radius: size.width * .70,
          ),
        ),
    );
    // Soft glow bottom-left.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          colors: [
            const Color(0xFFCC88FF).withValues(alpha: .10 + .08 * t),
            Colors.transparent,
          ],
        ).createShader(
          Rect.fromCircle(
            center: Offset(size.width * .05, size.height * 1.05),
            radius: size.width * .55,
          ),
        ),
    );
    // Faint rings.
    final rp = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .7;
    final rc = Offset(size.width * 1.08, size.height * .08);
    for (var i = 0; i < 5; i++) {
      rp.color = Colors.white.withValues(alpha: .025 + i * .009);
      canvas.drawCircle(rc, size.width * (.20 + i * .11), rp);
    }
    // Light sweep.
    final bx = -size.width * .3 + size.width * 1.6 * sweep;
    canvas.save();
    canvas.transform(
      Matrix4(
        math.cos(math.pi / 10), math.sin(math.pi / 10), 0, 0,
        -math.sin(math.pi / 10), math.cos(math.pi / 10), 0, 0,
        0, 0, 1, 0, 0, -size.height * .15, 0, 1,
      ).storage,
    );
    canvas.drawRect(
      Rect.fromLTWH(bx, -20, size.width * .18, size.height * 1.6),
      Paint()
        ..shader = LinearGradient(
          colors: [
            Colors.transparent,
            Colors.white.withValues(alpha: .06),
            Colors.white.withValues(alpha: .09),
            Colors.white.withValues(alpha: .06),
            Colors.transparent,
          ],
          stops: const [0.0, 0.25, 0.5, 0.75, 1.0],
        ).createShader(Rect.fromLTWH(bx, 0, size.width * .18, size.height)),
    );
    canvas.restore();
    // Top edge highlight.
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, 1.5),
      Paint()
        ..shader = LinearGradient(
          colors: [
            Colors.transparent,
            Colors.white.withValues(alpha: .30),
            Colors.transparent,
          ],
        ).createShader(Rect.fromLTWH(0, 0, size.width, 1.5)),
    );
    // Floating specks.
    final rng = math.Random(7);
    final pp = Paint()..style = PaintingStyle.fill;
    for (var i = 0; i < 14; i++) {
      final bx2 = rng.nextDouble() * size.width;
      final by2 = rng.nextDouble() * size.height;
      final phase = rng.nextDouble() * math.pi * 2;
      final spd = .3 + rng.nextDouble() * .6;
      final r = .6 + rng.nextDouble() * 1.6;
      final px = bx2 + math.sin(t * math.pi * 2 * spd + phase) * 8;
      final py = by2 + math.cos(t * math.pi * 2 * spd + phase) * 6;
      final a = (.05 + rng.nextDouble() * .08) *
          (0.5 + 0.5 * math.sin(t * math.pi * 2 + phase));
      pp.color = const Color(0xFFDDAAFF).withValues(alpha: a);
      canvas.drawCircle(Offset(px, py), r, pp);
    }
  }

  @override
  bool shouldRepaint(covariant _GlowPainter old) =>
      old.t != t || old.sweep != sweep;
}
