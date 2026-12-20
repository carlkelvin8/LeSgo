import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../../../core/utils/dark_aware_colors.dart';
import '../../../../common/merchant_icons.dart';

const Color kMerchantProfilePurple = Color(0xFF5F2D82);

/// Page background for the Profile tab: very light grey so white cards lift.
Color merchantProfileBg(BuildContext context) =>
    context.bg(const Color(0xFFF5F4F8));

/// A white, softly shadowed card holding [children] as a grouped list, with an
/// inset hairline between rows (the iOS "inset grouped" look).
class MerchantGroupCard extends StatelessWidget {
  final List<Widget> children;
  final EdgeInsetsGeometry? padding;

  const MerchantGroupCard({super.key, required this.children, this.padding});

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        rows.add(
          Divider(
            height: 1,
            thickness: 0.6,
            indent: 60,
            color: context.brd(const Color(0xFFECEAF0)),
          ),
        );
      }
      rows.add(children[i]);
    }
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: context.surf(Colors.white),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(mainAxisSize: MainAxisSize.min, children: rows),
    );
  }
}

/// Coloured rounded-square icon tile, as in iOS Settings.
class MerchantIconTile extends StatelessWidget {
  final MerchantIconData icon;
  final Color color;
  final double size;

  const MerchantIconTile({
    super.key,
    required this.icon,
    required this.color,
    this.size = 34,
  });

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(size * 0.28),
    ),
    alignment: Alignment.center,
    child: MerchantIcon(icon, size: size * 0.56, color: Colors.white),
  );
}

/// One row of a [MerchantGroupCard]: tile, title, optional value and trailing
/// widget, chevron when it navigates.
class MerchantGroupRow extends StatelessWidget {
  final MerchantIconData icon;
  final Color tileColor;
  final String title;
  final String? value;
  final Color? valueColor;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool showChevron;
  final bool destructive;

  const MerchantGroupRow({
    super.key,
    required this.icon,
    required this.tileColor,
    required this.title,
    this.value,
    this.valueColor,
    this.trailing,
    this.onTap,
    this.showChevron = false,
    this.destructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final muted = context.sub(const Color(0xFF8E8A94));
    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            MerchantIconTile(icon: icon, color: tileColor),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'TT Fors',
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                  color: destructive
                      ? const Color(0xFFDC2626)
                      : context.txt(const Color(0xFF1C1B1F)),
                ),
              ),
            ),
            if (value != null) ...[
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  value!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'TT Fors',
                    fontSize: 15,
                    fontWeight: valueColor == null
                        ? FontWeight.w400
                        : FontWeight.w600,
                    color: valueColor ?? muted,
                  ),
                ),
              ),
            ],
            if (trailing != null) ...[const SizedBox(width: 8), trailing!],
            if (showChevron) ...[
              const SizedBox(width: 4),
              MerchantIcon(MerchantIcons.chevronRight, size: 18, color: muted),
            ],
          ],
        ),
      ),
    );
    if (onTap == null) return content;
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap!();
      },
      child: content,
    );
  }
}

/// Bold section title with an optional trailing widget.
class MerchantSectionTitle extends StatelessWidget {
  final String title;
  final Widget? trailing;

  const MerchantSectionTitle(this.title, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontFamily: 'TT Fors',
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: context.txt(const Color(0xFF1C1B1F)),
            ),
          ),
        ),
        if (trailing != null) trailing!,
      ],
    ),
  );
}
