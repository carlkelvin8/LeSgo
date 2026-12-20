import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/state/user_session_epoch.dart';
import '../../../../core/utils/cod_eligibility.dart';
import '../../../../data/data_source/document_remote_datasource.dart';

class CodEligibilityState {
  const CodEligibilityState({
    this.eligibility = CodEligibility.allowed,
    this.isLoading = false,
  });

  /// The last answer from the server; cash is allowed until there is one.
  final CodEligibility eligibility;
  final bool isLoading;
}

class CodEligibilityNotifier extends StateNotifier<CodEligibilityState> {
  CodEligibilityNotifier() : super(const CodEligibilityState());

  int _request = 0;

  /// Asks the server again, e.g. to pick up an admin approval. Keeps the last
  /// answer when it cannot be reached; orders are still checked server-side.
  Future<CodEligibility> refresh() async {
    if (!mounted) return CodEligibility.allowed;
    final request = ++_request;
    state = CodEligibilityState(
      eligibility: state.eligibility,
      isLoading: true,
    );

    CodEligibility? fresh;
    try {
      final status = await getIt<DocumentRemoteDataSource>()
          .getVerificationStatus()
          .timeout(const Duration(seconds: 8));
      fresh = CodEligibility.fromStatus(status);
    } catch (_) {}

    // The account changed while waiting.
    if (!mounted) return CodEligibility.allowed;
    // A newer request owns the state.
    if (request != _request) return fresh ?? state.eligibility;
    state = CodEligibilityState(eligibility: fresh ?? state.eligibility);
    return state.eligibility;
  }
}

/// Cash eligibility of the signed-in customer. A new session starts empty, so
/// one account never sees another's lock.
final codEligibilityProvider =
    StateNotifierProvider<CodEligibilityNotifier, CodEligibilityState>((ref) {
      ref.watch(userSessionEpochProvider);
      return CodEligibilityNotifier();
    });

/// The last state the customer was told about, so the prompt does not reopen on
/// every booking screen.
final codAdvisorySeenProvider = StateProvider<IdentityStatus?>((ref) {
  ref.watch(userSessionEpochProvider);
  return null;
});
