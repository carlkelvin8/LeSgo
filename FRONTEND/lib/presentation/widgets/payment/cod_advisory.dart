import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/routers/app_router.dart';
import '../../../core/constants/routers/main/main_routes.dart';
import '../../../core/utils/app_localization.dart';
import '../../../core/utils/cod_eligibility.dart';
import '../../provider/main/documents/cod_eligibility_provider.dart';
import '../../provider/main/lespay/lespay_provider.dart';
import '../../screens/main/documents/identity_onboarding_screen.dart';
import '../booking/common/order_design.dart';

enum CodAdvisoryChoice { topUp, submitId }

bool _isFilipino(dynamic ref) =>
    ref.read(appLanguageProvider) == AppLanguage.filipino;

/// Explains why cash is disabled and offers LesPay while the ID is verified.
/// [ref] is a `Ref` or a `WidgetRef`.
Future<void> showCodAdvisory(
  BuildContext context,
  dynamic ref,
  CodEligibility eligibility,
) async {
  final filipino = _isFilipino(ref);
  ref.read(codAdvisorySeenProvider.notifier).state = eligibility.status;

  final choice = await showDialog<CodAdvisoryChoice>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      icon: Icon(
        eligibility.status == IdentityStatus.pending
            ? Icons.hourglass_top_rounded
            : Icons.badge_outlined,
        color: OrderDesign.accent(dialogContext),
        size: 32,
      ),
      title: Text(
        eligibility.title(filipino: filipino),
        textAlign: TextAlign.center,
      ),
      content: SingleChildScrollView(
        child: Text(
          eligibility.message(filipino: filipino),
          textAlign: TextAlign.center,
        ),
      ),
      actions: [
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(CodAdvisoryChoice.topUp),
              child: Text(filipino ? 'Mag-top up sa LesPay' : 'Top up LesPay'),
            ),
            if (eligibility.canSubmitId) ...[
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () =>
                    Navigator.of(dialogContext).pop(CodAdvisoryChoice.submitId),
                child: Text(eligibility.submitIdLabel(filipino: filipino)),
              ),
            ],
            const SizedBox(height: 4),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      ],
    ),
  );

  if (choice == null || !context.mounted) return;
  await runCodAdvisoryChoice(context, ref, choice);
}

Future<void> runCodAdvisoryChoice(
  BuildContext context,
  dynamic ref,
  CodAdvisoryChoice choice,
) async {
  switch (choice) {
    case CodAdvisoryChoice.topUp:
      await AppRouter.push(context, MainRoutes.lespay);
      if (!context.mounted) return;
      ref.read(lespayProvider.notifier).refreshBalance();
    case CodAdvisoryChoice.submitId:
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) =>
              const IdentityOnboardingScreen(returnToPreviousScreen: true),
        ),
      );
  }
  if (!context.mounted) return;
  await ref.read(codEligibilityProvider.notifier).refresh();
}

/// Persistent notice under the payment options while cash is disabled.
class CodAdvisoryNotice extends ConsumerWidget {
  const CodAdvisoryNotice({super.key, required this.eligibility});

  final CodEligibility eligibility;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filipino = ref.watch(appLanguageProvider) == AppLanguage.filipino;
    final colors = Theme.of(context).colorScheme;
    final accent = OrderDesign.accent(context);

    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        key: const Key('cod-advisory-notice'),
        width: double.infinity,
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        decoration: BoxDecoration(
          color: OrderDesign.tint(context),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: accent.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.info_outline_rounded, size: 18, color: accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    eligibility.title(filipino: filipino),
                    style: TextStyle(
                      fontFamily: 'TT Fors',
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: colors.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              eligibility.message(filipino: filipino),
              style: TextStyle(
                fontFamily: 'TT Fors',
                fontSize: 12,
                height: 1.4,
                color: colors.onSurfaceVariant,
              ),
            ),
            Wrap(
              spacing: 4,
              children: [
                TextButton(
                  onPressed: () => runCodAdvisoryChoice(
                    context,
                    ref,
                    CodAdvisoryChoice.topUp,
                  ),
                  child: Text(
                    filipino ? 'Mag-top up sa LesPay' : 'Top up LesPay',
                  ),
                ),
                if (eligibility.canSubmitId)
                  TextButton(
                    onPressed: () => runCodAdvisoryChoice(
                      context,
                      ref,
                      CodAdvisoryChoice.submitId,
                    ),
                    child: Text(eligibility.submitIdLabel(filipino: filipino)),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
